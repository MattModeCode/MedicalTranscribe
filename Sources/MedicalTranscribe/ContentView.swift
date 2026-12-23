import SwiftUI
import TranscribeCore
import UniformTypeIdentifiers

struct ContentView: View {
    @Environment(AppModel.self) private var app
    @AppStorage("showTimestamps") private var timestamps = true
    @AppStorage("showSpeakers") private var speakers = true
    @State private var isTargeted = false

    var body: some View {
        @Bindable var app = app
        content
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .overlay {
                if isTargeted && app.canTranscribe {
                    RoundedRectangle(cornerRadius: 12)
                        .strokeBorder(.tint, lineWidth: 3)
                        .padding(8)
                        .allowsHitTesting(false)
                }
            }
            .dropDestination(for: URL.self) { urls, _ in
                guard app.canTranscribe, let url = urls.first else { return false }
                app.open(url)
                return true
            } isTargeted: { isTargeted = $0 }
            .onOpenURL { app.open($0) }
            .toolbar { toolbar }
            .fileImporter(isPresented: $app.isImporting, allowedContentTypes: [.audio, .movie]) { result in
                switch result {
                case .success(let url): app.open(url)
                case .failure(let error): app.error = error.localizedDescription
                }
            }
            .fileExporter(
                isPresented: $app.isExporting,
                document: TextFile(text: app.transcript?.text(timestamps: timestamps, speakers: speakers) ?? ""),
                contentType: .plainText, defaultFilename: app.recordingName
            ) { result in
                if case .failure(let error) = result { app.error = error.localizedDescription }
            }
            .alert("Something went wrong", isPresented: .init(get: { app.error != nil }, set: { if !$0 { app.error = nil } })) {
            } message: { Text(app.error ?? "") }
    }

    @ViewBuilder private var content: some View {
        switch app.phase {
        case .working(let name, let progress):
            WorkingView(name: name, progress: progress)
        case .done(let name, let transcript):
            TranscriptView(transcript: transcript, timestamps: timestamps, speakers: speakers)
                .navigationTitle(name)
        case .idle where app.isSettingUp:
            SetupView()
        case .idle:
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
                .disabled(app.isWorking)
            }
        }
        if let transcript = app.transcript {
            ToolbarItemGroup {
                Toggle("Timestamps", systemImage: "clock", isOn: $timestamps)
                    .help(timestamps ? "Hide timestamps" : "Show timestamps")
                Toggle("Speakers", systemImage: "person.2", isOn: $speakers)
                    .help(speakers ? "Hide speakers" : "Show speakers")
                    .disabled(transcript.speakerCount < 2)
            }
            ToolbarItemGroup {
                Button("Copy", systemImage: "doc.on.doc") { app.copy(timestamps: timestamps, speakers: speakers) }
                    .help("Copy the transcript as shown")
                Button("Export", systemImage: "square.and.arrow.up") { app.isExporting = true }
                    .help("Save the transcript as a text file")
                Button("Open Recording", systemImage: "plus") { app.isImporting = true }
                    .help("Transcribe another recording")
            }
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
    let transcript: Transcript
    let timestamps: Bool
    let speakers: Bool

    private static let colours: [Color] = [.blue, .orange, .green, .purple, .pink, .teal, .brown, .indigo]
    private var showsSpeakers: Bool { speakers && transcript.speakerCount > 1 }

    var body: some View {
        if transcript.turns.isEmpty {
            ContentUnavailableView("No speech found", systemImage: "waveform.slash",
                                   description: Text("The recording may be silent or too quiet."))
        } else {
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 14) {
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
                if showsSpeakers, let speaker = turn.speaker {
                    HStack(spacing: 6) {
                        Circle().fill(Self.colours[(speaker - 1) % Self.colours.count]).frame(width: 8, height: 8)
                        Text("Speaker \(speaker)").font(.subheadline.weight(.semibold))
                    }
                }
                Text(turn.text).lineSpacing(3).textSelection(.enabled)
            }
        }
        .accessibilityElement(children: .combine)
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

private struct TextFile: FileDocument {
    static let readableContentTypes = [UTType.plainText]
    let text: String
    init(text: String) { self.text = text }
    init(configuration: ReadConfiguration) throws { throw CocoaError(.featureUnsupported) }
    func fileWrapper(configuration: WriteConfiguration) -> FileWrapper { FileWrapper(regularFileWithContents: Data(text.utf8)) }
}
