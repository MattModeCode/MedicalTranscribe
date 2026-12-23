import AppKit
import Observation
import TranscribeCore

@MainActor @Observable
final class AppModel {
    enum Install: Equatable { case downloading(Double), optimizing }
    enum Place: Hashable { case all, folder(Folder.ID) }
    /// What the naming dialog is naming.
    enum Naming { case record(Record.ID), folder(Folder.ID), newFolder(for: Set<Record.ID>), speaker(Int, in: Record.ID) }
    enum Deletion { case records(Set<Record.ID>), folder(Folder) }

    private(set) var records: [Record] = []
    private(set) var folders: [Folder] = []
    private(set) var working: (name: String, progress: Double)?
    private(set) var installs: [String: Install] = [:]
    private(set) var installed: Set<String> = []
    var place: Place? = .all
    var selection: Set<Record.ID> = []
    var search = ""
    var error: String?
    var naming: Naming?
    var newName = ""
    var deletion: Deletion?
    var isImporting = false
    var modelID: String { didSet { UserDefaults.standard.set(modelID, forKey: "modelID") } }

    private let library = Library()
    private let store = ModelStore()
    private let transcriber = Transcriber()
    private var work: Task<Void, Never>?
    private var downloads: [String: Task<Void, Never>] = [:]

    init() {
        modelID = UserDefaults.standard.string(forKey: "modelID") ?? SpeechModel.speech[0].id
        refresh()
        attempt {
            let saved = try library.load()
            (records, folders) = (saved.records, saved.folders)
            if saved.unreadable > 0 {
                error = "\(saved.unreadable) saved file(s) could not be read. They were left in place and not deleted."
            }
        }
    }

    var installedSpeech: [SpeechModel] { SpeechModel.speech.filter { installed.contains($0.id) } }
    var model: SpeechModel? { installedSpeech.first { $0.id == modelID } ?? installedSpeech.first }
    /// Stays true until speaker detection is ready too, so the first transcript is not missing its speakers.
    var isSettingUp: Bool { model.map { installs[$0.id] != nil || installs[SpeechModel.speakers.id] != nil } ?? true }
    var canTranscribe: Bool { !isSettingUp && working == nil }

    /// The open transcript, when exactly one is selected.
    var record: Record? { selection.count == 1 ? records.first { selection.contains($0.id) } : nil }
    var placeName: String {
        if case .folder(let id) = place, let folder = folders.first(where: { $0.id == id }) { folder.name } else { "All Transcripts" }
    }
    var visible: [Record] {
        records.filter { record in
            if case .folder(let id) = place, record.folder != id { return false }
            return search.isEmpty || record.matches(search)
        }
    }

    // MARK: Transcribing

    func open(_ url: URL) {
        guard canTranscribe, let model else { return }
        let name = url.deletingPathExtension().lastPathComponent
        let speakers = installed.contains(SpeechModel.speakers.id)
            ? (model: SpeechModel.speakers, directory: store.directory(for: .speakers)) : nil
        let previous = selection
        selection = []
        working = (name, 0)
        work = Task {
            let scoped = url.startAccessingSecurityScopedResource()
            // Keeps full speed, and keeps the Mac awake, while the app is in the background.
            let activity = ProcessInfo.processInfo.beginActivity(options: .userInitiated, reason: "Transcribing a recording")
            defer {
                ProcessInfo.processInfo.endActivity(activity)
                if scoped { url.stopAccessingSecurityScopedResource() }
                working = nil
            }
            do {
                let transcript = try await transcriber.transcribe(
                    url, model: model, in: store.directory(for: model), speakers: speakers
                ) { value in
                    Task { @MainActor in if let shown = self.working?.progress, value > shown { self.working?.progress = value } }
                }
                var folder: Folder.ID?
                if case .folder(let id) = place { folder = id }
                let record = Record(name: name, folder: folder, transcript: transcript)
                records.insert(record, at: 0)
                attempt { try library.save(record) }
                // Leave the reader where they are if they opened something else meanwhile.
                if selection.isEmpty { (selection, search) = ([record.id], "") }
            } catch {
                if selection.isEmpty { selection = previous }
                if !Task.isCancelled { self.error = error.localizedDescription }
            }
        }
    }

    func cancel() { work?.cancel() }

    // MARK: Library

    func update(_ id: Record.ID, _ change: (inout Record) -> Void) {
        guard let i = records.firstIndex(where: { $0.id == id }) else { return }
        change(&records[i])
        attempt { try library.save(records[i]) }
    }

    func move(_ ids: Set<Record.ID>, to folder: Folder.ID?) {
        for id in ids { update(id) { $0.folder = folder } }
    }

    func rename(_ target: Naming) {
        newName = switch target {
        case .record(let id): records.first { $0.id == id }?.name ?? ""
        case .folder(let id): folders.first { $0.id == id }?.name ?? ""
        case .newFolder: ""
        case .speaker(let speaker, let id): records.first { $0.id == id }?.transcript.speakerNames[speaker] ?? ""
        }
        naming = target
    }

    func saveName(_ target: Naming) {
        let name = newName.trimmingCharacters(in: .whitespacesAndNewlines)
        if case .speaker(let speaker, let id) = target {
            // An empty name goes back to "Speaker 1".
            return update(id) { $0.transcript.speakerNames[speaker] = name.isEmpty ? nil : name }
        }
        guard !name.isEmpty else { return }
        switch target {
        case .record(let id): update(id) { $0.name = name }
        case .folder(let id):
            guard let i = folders.firstIndex(where: { $0.id == id }) else { return }
            folders[i].name = name
            attempt { try library.save(folders) }
        case .newFolder(let ids):
            let folder = Folder(name: name)
            folders.append(folder)
            attempt { try library.save(folders) }
            move(ids, to: folder.id)
        case .speaker: break
        }
    }

    func delete(_ target: Deletion) {
        switch target {
        case .records(let ids):
            for id in ids {
                attempt {
                    try library.delete(id)
                    records.removeAll { $0.id == id }
                    selection.remove(id)
                }
            }
        case .folder(let folder):
            move(Set(records.filter { $0.folder == folder.id }.map(\.id)), to: nil)
            folders.removeAll { $0.id == folder.id }
            if place == .folder(folder.id) { place = .all }
            attempt { try library.save(folders) }
        }
    }

    private func attempt(_ action: () throws -> Void) {
        do { try action() } catch { self.error = error.localizedDescription }
    }

    // MARK: Sharing

    func copy(timestamps: Bool, speakers: Bool) {
        guard let record else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(record.transcript.text(timestamps: timestamps, speakers: speakers), forType: .string)
    }

    /// One transcript asks for a file name. Several ask for a folder and are saved under their own names.
    func export(_ ids: Set<Record.ID>, as format: ExportFormat, timestamps: Bool, speakers: Bool) {
        let chosen = records.filter { ids.contains($0.id) }
        let write = { (record: Record, url: URL) in
            try format.data(record, timestamps: timestamps, speakers: speakers).write(to: url, options: .atomic)
        }
        if chosen.count == 1 {
            let panel = NSSavePanel()
            panel.allowedContentTypes = [format.type]
            panel.nameFieldStringValue = chosen[0].title
            guard panel.runModal() == .OK, let url = panel.url else { return }
            attempt { try write(chosen[0], url) }
        } else if chosen.count > 1 {
            let panel = NSOpenPanel()
            (panel.canChooseFiles, panel.canChooseDirectories, panel.canCreateDirectories) = (false, true, true)
            panel.prompt = "Export"
            panel.message = "Choose a folder for \(chosen.count) transcripts."
            guard panel.runModal() == .OK, let folder = panel.url else { return }
            attempt { for record in chosen { try write(record, format.unusedURL(for: record.title, in: folder)) } }
        }
    }

    // MARK: Models

    func download(_ model: SpeechModel) {
        guard downloads[model.id] == nil else { return }
        installs[model.id] = .downloading(0)
        downloads[model.id] = Task {
            defer { installs[model.id] = nil; downloads[model.id] = nil; refresh() }
            do {
                try await store.download(model) { value in
                    Task { @MainActor in
                        if case .downloading = self.installs[model.id] { self.installs[model.id] = .downloading(value) }
                    }
                }
                installs[model.id] = .optimizing
                // Compiles the model for this Mac now, so the first transcription is fast.
                if working == nil { try await transcriber.prepare(model, in: store.directory(for: model)) }
                if model.id != SpeechModel.speakers.id { modelID = model.id }
            } catch {
                if !Task.isCancelled { self.error = error.localizedDescription }
            }
        }
        // Speakers are part of every transcript by default, so fetch that model along with the first speech model.
        if model.id != SpeechModel.speakers.id, !installed.contains(SpeechModel.speakers.id) { download(.speakers) }
    }

    func cancelDownload(_ model: SpeechModel) { downloads[model.id]?.cancel() }

    func delete(_ model: SpeechModel) {
        Task {
            await transcriber.unload()
            do { try store.delete(model) } catch { self.error = error.localizedDescription }
            refresh()
        }
    }

    private func refresh() {
        installed = Set((SpeechModel.speech + [.speakers]).filter(store.isInstalled).map(\.id))
    }
}
