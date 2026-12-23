import AppKit
import Observation
import TranscribeCore

@MainActor @Observable
final class AppModel {
    enum Phase {
        case idle
        case working(name: String, progress: Double)
        case done(name: String, Transcript)
    }
    enum Install: Equatable { case downloading(Double), optimizing }

    private(set) var phase = Phase.idle
    private(set) var installs: [String: Install] = [:]
    private(set) var installed: Set<String> = []
    var error: String?
    var isImporting = false
    var isExporting = false
    var modelID: String { didSet { UserDefaults.standard.set(modelID, forKey: "modelID") } }

    private let store = ModelStore()
    private let transcriber = Transcriber()
    private var work: Task<Void, Never>?
    private var downloads: [String: Task<Void, Never>] = [:]

    init() {
        modelID = UserDefaults.standard.string(forKey: "modelID") ?? SpeechModel.speech[0].id
        refresh()
    }

    var installedSpeech: [SpeechModel] { SpeechModel.speech.filter { installed.contains($0.id) } }
    var model: SpeechModel? { installedSpeech.first { $0.id == modelID } ?? installedSpeech.first }
    /// Stays true until speaker detection is ready too, so the first transcript is not missing its speakers.
    var isSettingUp: Bool { model.map { installs[$0.id] != nil || installs[SpeechModel.speakers.id] != nil } ?? true }
    var isWorking: Bool { if case .working = phase { true } else { false } }
    var canTranscribe: Bool { !isSettingUp && !isWorking }
    var transcript: Transcript? { if case .done(_, let transcript) = phase { transcript } else { nil } }
    var recordingName: String { if case .done(let name, _) = phase { name } else { "Transcript" } }

    // MARK: Transcribing

    func open(_ url: URL) {
        guard canTranscribe, let model else { return }
        let name = url.deletingPathExtension().lastPathComponent
        let previous = phase
        let speakers = installed.contains(SpeechModel.speakers.id)
            ? (model: SpeechModel.speakers, directory: store.directory(for: .speakers)) : nil
        phase = .working(name: name, progress: 0)
        work = Task {
            let scoped = url.startAccessingSecurityScopedResource()
            // Keeps full speed, and keeps the Mac awake, while the app is in the background.
            let activity = ProcessInfo.processInfo.beginActivity(options: .userInitiated, reason: "Transcribing a recording")
            defer {
                ProcessInfo.processInfo.endActivity(activity)
                if scoped { url.stopAccessingSecurityScopedResource() }
            }
            do {
                let transcript = try await transcriber.transcribe(
                    url, model: model, in: store.directory(for: model), speakers: speakers
                ) { value in
                    Task { @MainActor in
                        if case .working(name, let shown) = self.phase, value > shown {
                            self.phase = .working(name: name, progress: value)
                        }
                    }
                }
                phase = .done(name: name, transcript)
            } catch {
                phase = previous
                if !Task.isCancelled { self.error = error.localizedDescription }
            }
        }
    }

    func cancel() { work?.cancel() }

    func copy(timestamps: Bool, speakers: Bool) {
        guard let transcript else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(transcript.text(timestamps: timestamps, speakers: speakers), forType: .string)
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
                if !isWorking { try await transcriber.prepare(model, in: store.directory(for: model)) }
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
