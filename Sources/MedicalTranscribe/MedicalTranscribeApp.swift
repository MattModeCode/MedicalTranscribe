import SwiftUI

@main
struct MedicalTranscribeApp: App {
    @State private var app = AppModel()

    var body: some Scene {
        Window("MedicalTranscribe", id: "main") {
            ContentView()
                .environment(app)
                .frame(minWidth: 820, minHeight: 460)
        }
        .defaultSize(width: 1080, height: 700)
        .commands { TranscriptCommands(app: app) }

        Settings {
            ModelList()
                .environment(app)
                .frame(width: 540, height: 460)
        }
    }
}

struct TranscriptCommands: Commands {
    let app: AppModel
    @AppStorage("showTimestamps") private var timestamps = true
    @AppStorage("showSpeakers") private var speakers = true

    var body: some Commands {
        CommandGroup(replacing: .newItem) {
            Button("Open Recording…") { app.isImporting = true }
                .keyboardShortcut("o")
                .disabled(!app.canTranscribe)
            Button("New Folder…") { app.rename(.newFolder(for: [])) }
                .keyboardShortcut("n", modifiers: [.command, .shift])
        }
        CommandGroup(replacing: .saveItem) {
            ForEach(ExportFormat.allCases, id: \.self) { format in
                Button("Export as \(format.name)…") {
                    app.export(app.selection, as: format, timestamps: timestamps, speakers: speakers)
                }
                .keyboardShortcut("s", modifiers: format == .text ? .command : [.command, .shift])
            }
            .disabled(app.selection.isEmpty)
            Divider()
            Button("Rename…") { if let record = app.record { app.rename(.record(record.id)) } }
                .disabled(app.record == nil)
            Menu("Rename Speaker") {
                if let record = app.record {
                    ForEach(record.transcript.speakers, id: \.self) { speaker in
                        Button("\(record.transcript.name(of: speaker))…") { app.rename(.speaker(speaker, in: record.id)) }
                    }
                }
            }
            .disabled(app.record?.transcript.speakers.isEmpty ?? true)
            Button("Delete…") { app.deletion = .records(app.selection) }
                .disabled(app.selection.isEmpty)
        }
        CommandGroup(after: .pasteboard) {
            Button("Copy Transcript") { app.copy(timestamps: timestamps, speakers: speakers) }
                .keyboardShortcut("c", modifiers: [.command, .shift])
                .disabled(app.record == nil)
        }
        CommandGroup(before: .toolbar) {
            Toggle("Show Timestamps", isOn: $timestamps)
            Toggle("Show Speakers", isOn: $speakers)
            Divider()
        }
    }
}
