import Foundation
import TranscribeCore

// mt-cli <audio file> [model id] [--plain] [--models <folder>]
// Downloads the model on first use, then prints the transcript and how long it took.
var arguments = Array(CommandLine.arguments.dropFirst())
let plain = arguments.contains("--plain")
arguments.removeAll { $0 == "--plain" }
var store = ModelStore()
if let i = arguments.firstIndex(of: "--models"), i + 1 < arguments.count {
    store = ModelStore(root: URL(filePath: arguments[i + 1]))
    arguments.removeSubrange(i...i + 1)
}
func log(_ line: String) { FileHandle.standardError.write(Data((line + "\n").utf8)) }

guard let file = arguments.first,
      let model = arguments.count > 1 ? SpeechModel.speech.first(where: { $0.id == arguments[1] }) : SpeechModel.speech[0]
else {
    log("usage: mt-cli <audio file> [\(SpeechModel.speech.map(\.id).joined(separator: "|"))] [--plain] [--models <folder>]")
    exit(2)
}
let transcriber = Transcriber()
for item in [model, .speakers] {
    if !store.isInstalled(item) {
        log("Downloading \(item.name)")
        try await store.download(item) { _ in }
    }
    let start = ContinuousClock.now
    try await transcriber.prepare(item, in: store.directory(for: item))
    log("Loaded \(item.name) in \(ContinuousClock.now - start)")
}
let transcript = try await transcriber.transcribe(
    URL(filePath: file), model: model, in: store.directory(for: model),
    speakers: (.speakers, store.directory(for: .speakers)))
print(transcript.text(timestamps: !plain, speakers: !plain))
log(String(format: "%.0f s of audio in %.2f s, %d speakers", transcript.duration, transcript.processingTime, transcript.speakers.count))
