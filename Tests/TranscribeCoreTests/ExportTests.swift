import AppKit
import Testing
@testable import MedicalTranscribe
@testable import TranscribeCore

@MainActor @Test func wordExportReadsBackAndNeverOverwrites() throws {
    let folder = URL.temporaryDirectory.appending(path: UUID().uuidString)
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: folder) }

    var transcript = Transcript(turns: [
        .init(id: 0, speaker: 1, start: 0, text: "Début: 5 µg daily?"), .init(id: 1, speaker: 2, start: 65, text: "Yes."),
    ], duration: 70)
    transcript.speakerNames[2] = "Mrs Okafor"
    let record = Record(name: "BP 120/80", folder: nil, transcript: transcript)

    for _ in 0..<2 {
        let url = ExportFormat.word.unusedURL(for: record.title, in: folder)
        try ExportFormat.word.data(record, timestamps: true, speakers: true).write(to: url)
    }
    let names = try FileManager.default.contentsOfDirectory(atPath: folder.path).sorted()
    #expect(names == ["BP 120-80 2.docx", "BP 120-80.docx"])
    let text = try NSAttributedString(url: folder.appending(path: names[1]), options: [:], documentAttributes: nil).string
    #expect(text.contains("BP 120/80") && text.contains("[00:00] Speaker 1: Début: 5 µg daily?"))
    #expect(text.contains("[01:05] Mrs Okafor: Yes."))
}
