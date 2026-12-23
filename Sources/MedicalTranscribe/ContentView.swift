import SwiftUI
import TranscribeCore

struct ContentView: View {
    @Environment(AppModel.self) private var app
    @AppStorage("showTimestamps") private var timestamps = true
    @AppStorage("showSpeakers") private var speakers = true
    @State private var isTargeted = false

    var body: some View {
        @Bindable var app = app
        NavigationSplitView {
            FolderList().navigationSplitViewColumnWidth(min: 160, ideal: 190)
        } content: {
            RecordList()
                .navigationTitle(app.placeName)
                .navigationSplitViewColumnWidth(min: 220, ideal: 270)
        } detail: {
            detail
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .toolbar { toolbar }
        }
        .searchable(text: $app.search, placement: .sidebar, prompt: "Names and text")
        .overlay {
            if isTargeted && app.canTranscribe {
                RoundedRectangle(cornerRadius: 12)
                    .strokeBorder(.tint, lineWidth: 3)
                    .padding(8)
                    .allowsHitTesting(false)
            }
        }
        .dropDestination(for: URL.self) { urls, _ in
            guard app.canTranscribe, let url = urls.first(where: \.isFileURL) else { return false }
            app.open(url)
            return true
        } isTargeted: { isTargeted = $0 }
        .onOpenURL { app.open($0) }
        .fileImporter(isPresented: $app.isImporting, allowedContentTypes: [.audio, .movie]) { result in
            switch result {
            case .success(let url): app.open(url)
            case .failure(let error): app.error = error.localizedDescription
            }
        }
        .modifier(LibraryDialogs())
        .alert("Something went wrong", isPresented: .init(get: { app.error != nil }, set: { if !$0 { app.error = nil } })) {
        } message: { Text(app.error ?? "") }
    }

    @ViewBuilder private var detail: some View {
        if let record = app.record {
            // A new identity per transcript, so scroll position and focus do not carry over.
            TranscriptView(record: record, timestamps: timestamps, speakers: speakers).id(record.id)
        } else if app.selection.count > 1 {
            ContentUnavailableView("\(app.selection.count) Transcripts Selected", systemImage: "doc.on.doc")
        } else if let working = app.working {
            WorkingView(name: working.name, progress: working.progress)
        } else if app.isSettingUp {
            SetupView()
        } else {
            ContentUnavailableView {
                Label("Drop a recording here", systemImage: "waveform")
            } description: {
                Text("Audio and video files are transcribed on this Mac and never leave it.")
            } actions: {
                Button("Choose File…") { app.isImporting = true }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.large)
            }
        }
    }

    @ToolbarContentBuilder private var toolbar: some ToolbarContent {
        @Bindable var app = app
        if app.installedSpeech.count > 1 {
            ToolbarItem {
                Picker("Recording type", selection: Binding(get: { app.model?.id ?? "" }, set: { app.modelID = $0 })) {
                    ForEach(app.installedSpeech) { Text($0.use).tag($0.id) }
                }
                .help("Choose the model for the next recording")
                .disabled(app.working != nil)
            }
        }
        if let record = app.record {
            ToolbarItemGroup {
                Toggle("Timestamps", systemImage: "clock", isOn: $timestamps)
                    .help(timestamps ? "Hide timestamps" : "Show timestamps")
                Toggle("Speakers", systemImage: "person.2", isOn: $speakers)
                    .help(speakers ? "Hide speakers" : "Show speakers")
                    .disabled(record.transcript.speakers.count < 2)
            }
            ToolbarItem {
                Button("Copy", systemImage: "doc.on.doc") { app.copy(timestamps: timestamps, speakers: speakers) }
                    .help("Copy the transcript as shown")
            }
        }
        if !app.selection.isEmpty {
            ToolbarItem {
                Menu("Export", systemImage: "square.and.arrow.up") {
                    ForEach(ExportFormat.allCases, id: \.self) { format in
                        Button("Export as \(format.name)…") {
                            app.export(app.selection, as: format, timestamps: timestamps, speakers: speakers)
                        }
                    }
                }
                .help("Save as a file, as shown")
            }
        }
        ToolbarItem {
            Button("Open Recording", systemImage: "plus") { app.isImporting = true }
                .help("Transcribe a recording")
                .disabled(!app.canTranscribe)
        }
    }
}

private struct WorkingView: View {
    @Environment(AppModel.self) private var app
    let name: String
    let progress: Double

    var body: some View {
        VStack(spacing: 16) {
            Text(name).font(.headline).lineLimit(1).truncationMode(.middle)
            // Reading the file and finding voices come first and report no progress of their own.
            ProgressView(value: progress > 0 ? progress : nil) { Text("Transcribing") }
                .progressViewStyle(.linear)
                .labelsHidden()
                .frame(width: 280)
            Button("Cancel", role: .cancel) { app.cancel() }
                .keyboardShortcut(.cancelAction)
        }
        .padding()
    }
}

private struct TranscriptView: View {
    @Environment(AppModel.self) private var app
    let record: Record
    let timestamps: Bool
    let speakers: Bool

    private static let colours: [Color] = [.blue, .orange, .green, .purple, .pink, .teal, .brown, .indigo]
    private var transcript: Transcript { record.transcript }
    private var showsSpeakers: Bool { speakers && transcript.speakers.count > 1 }

    var body: some View {
        if transcript.turns.isEmpty {
            ContentUnavailableView("No speech found", systemImage: "waveform.slash",
                                   description: Text("The recording may be silent or too quiet."))
        } else {
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 14) {
                    TextField("Name", text: Binding(
                        get: { record.name }, set: { name in app.update(record.id) { $0.name = name } }))
                    .textFieldStyle(.plain)
                    .font(.title.bold())
                    .help("Rename this transcript")
                    ForEach(transcript.turns) { turn in row(turn) }
                }
                .frame(maxWidth: 720, alignment: .leading)
                .padding(24)
                .frame(maxWidth: .infinity)
            }
            .safeAreaInset(edge: .bottom, spacing: 0) { footer }
        }
    }

    private func row(_ turn: Transcript.Turn) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 16) {
            if timestamps {
                Text(Transcript.clock(turn.start, in: transcript.duration))
                    .font(.callout.monospacedDigit())
                    .foregroundStyle(.secondary)
                    .frame(width: 60, alignment: .trailing)
            }
            VStack(alignment: .leading, spacing: 3) {
                if showsSpeakers, let speaker = turn.speaker { speakerMenu(speaker, turn) }
                TextField("Empty paragraph", text: Binding(
                    get: { turn.text },
                    set: { text in app.update(record.id) { $0.transcript.turns[turn.id].text = text } }
                ), axis: .vertical)
                .textFieldStyle(.plain)
                .lineSpacing(3)
            }
        }
    }

    private func speakerMenu(_ speaker: Int, _ turn: Transcript.Turn) -> some View {
        Menu {
            Button("Rename “\(transcript.name(of: speaker))”…") { app.rename(.speaker(speaker, in: record.id)) }
            Section("Change who said this") {
                ForEach(transcript.speakers.filter { $0 != speaker }, id: \.self) { other in
                    Button(transcript.name(of: other)) {
                        app.update(record.id) { $0.transcript.turns[turn.id].speaker = other }
                    }
                }
            }
        } label: {
            HStack(spacing: 6) {
                Circle().fill(Self.colours[(speaker - 1) % Self.colours.count]).frame(width: 8, height: 8)
                Text(transcript.name(of: speaker)).font(.subheadline.weight(.semibold))
            }
        }
        .buttonStyle(.plain)
        .fixedSize()
        .help("Rename this speaker, or change who said this")
    }

    private var footer: some View {
        let length = Duration.seconds(transcript.duration).formatted(.units(allowed: [.hours, .minutes, .seconds], width: .narrow))
        let time = transcript.processingTime.formatted(.number.precision(.fractionLength(1)))
        return Text("\(length) transcribed in \(time) s. Check against the recording before clinical use.")
            .font(.footnote)
            .foregroundStyle(.secondary)
            .frame(maxWidth: .infinity)
            .padding(.vertical, 8)
            .background(.bar)
    }
}
