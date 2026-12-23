import SwiftUI

@main
struct MedicalTranscribeApp: App {
    @State private var app = AppModel()

    var body: some Scene {
        Window("MedicalTranscribe", id: "main") {
            ContentView()
                .environment(app)
                .frame(minWidth: 560, minHeight: 420)
        }
        .defaultSize(width: 760, height: 640)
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
        }
        CommandGroup(replacing: .saveItem) {
            Button("Export Transcript…") { app.isExporting = true }
                .keyboardShortcut("s")
                .disabled(app.transcript == nil)
        }
        CommandGroup(after: .pasteboard) {
            Button("Copy Transcript") { app.copy(timestamps: timestamps, speakers: speakers) }
                .keyboardShortcut("c", modifiers: [.command, .shift])
                .disabled(app.transcript == nil)
        }
        CommandGroup(before: .toolbar) {
            Toggle("Show Timestamps", isOn: $timestamps)
            Toggle("Show Speakers", isOn: $speakers)
            Divider()
        }
    }
}
