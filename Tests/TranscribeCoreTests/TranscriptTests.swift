import Foundation
import Testing
@testable import TranscribeCore

private func tokens(_ text: String, every step: Double = 0.5) -> [Token] {
    text.split(separator: " ").enumerated().map { Token(text: " " + $1, start: Double($0) * step) }
}

/// One entry per second: which speaker bits are on.
private func activity(_ perSecond: [UInt8]) -> SpeakerActivity {
    SpeakerActivity(frames: perSecond.flatMap { [UInt8](repeating: $0, count: 100) })
}

@Test func joinsWordPiecesFromBothTokenStyles() {
    let pieces = [Token(text: "\u{2581}chole", start: 1), Token(text: "cyst", start: 1.2), Token(text: "itis", start: 1.4),
                  Token(text: " and", start: 2)]
    let words = Transcript.words(from: pieces)
    #expect(words.map(\.text) == ["cholecystitis", "and"])
    #expect(words[0].start == 1 && abs(words[0].end - 1.6) < 0.001)
}

@Test func splitsTurnsBySpeaker() {
    // Two words a second. The first detected voice is slot 3, which must still be shown as Speaker 1.
    let transcript = Transcript(tokens: tokens("How are you? I feel sick."), activity: activity([8, 9, 1, 1]),
                                duration: 4, dictation: false)
    #expect(transcript.turns.map(\.text) == ["How are you?", "I feel sick."])
    #expect(transcript.turns.map(\.speaker) == [1, 2])
    #expect(transcript.text(timestamps: true, speakers: true)
        == "[00:00] Speaker 1: How are you?\n\n[00:01] Speaker 2: I feel sick.")
    #expect(transcript.text(timestamps: false, speakers: false) == "How are you?\n\nI feel sick.")
}

@Test func snapsLateSpeakerChangeToSentenceStart() {
    // "Did" is heard while speaker 1 is still marked active.
    let transcript = Transcript(tokens: tokens("It hurts. Did you measure it?", every: 1),
                                activity: activity([1, 1, 1, 2, 2, 2]), duration: 6, dictation: false)
    #expect(transcript.turns.map(\.text) == ["It hurts.", "Did you measure it?"])
}

@Test func keepsShortRepliesBetweenSentences() {
    let transcript = Transcript(tokens: tokens("Any pain? No. Any fever today?", every: 1),
                                activity: activity([1, 1, 2, 1, 1, 1]), duration: 6, dictation: false)
    #expect(transcript.turns.map(\.text) == ["Any pain?", "No.", "Any fever today?"])
}

@Test func hidesSpeakerLabelForOneVoice() {
    let transcript = Transcript(tokens: tokens("Take twice daily."), activity: activity([1, 1]), duration: 2, dictation: false)
    #expect(transcript.text(timestamps: false, speakers: true) == "Take twice daily.")
}

@Test func survivesSilenceAndMissingSpeakers() {
    #expect(Transcript(tokens: [], activity: activity([0]), duration: 1, dictation: true).turns.isEmpty)
    let noVoices = Transcript(tokens: tokens("Hello there."), activity: activity([0, 0]), duration: 2, dictation: false)
    #expect(noVoices.turns.map(\.speaker) == [nil])
    // Words can run a little past the last analysed frame.
    let late = Transcript(tokens: [Token(text: " Late.", start: 5)], activity: activity([1]), duration: 5, dictation: false)
    #expect(late.turns.first?.text == "Late.")
}

@Test func formatsDictation() {
    let spoken = "[EXAM TYPE] CT chest {period} {new paragraph} [FINDINGS] {colon} Clear {comma} no effusion {period} {hyphen} [unintelligible]"
    let transcript = Transcript(tokens: tokens(spoken), activity: nil, duration: 10, dictation: true)
    #expect(transcript.turns.map(\.text) == ["EXAM TYPE: CT chest.", "FINDINGS: Clear, no effusion. hyphen [unintelligible]"])
}

@Test func chunksCoverEverySampleAndCutInSilence() {
    var samples = (0..<16_000 * 60).map { sin(Float($0) * 0.05) }
    for i in 16_000 * 20..<16_000 * 21 { samples[i] = 0 }
    let chunks = Chunker.split(samples)
    #expect(chunks.first?.lowerBound == 0 && chunks.last?.upperBound == samples.count)
    #expect(zip(chunks, chunks.dropFirst()).allSatisfy { $0.upperBound == $1.lowerBound })
    #expect(chunks.allSatisfy { $0.count <= 16_000 * 25 })
    #expect((16_000 * 20..<16_000 * 21).contains(chunks[0].upperBound))
}

@Test func clockShowsHoursOnlyForLongRecordings() {
    #expect(Transcript.clock(249, in: 600) == "04:09")
    #expect(Transcript.clock(249, in: 4000) == "0:04:09")
}

@Test func rejectsTamperedDownload() async throws {
    let root = URL.temporaryDirectory.appending(path: UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    let file = ModelFile(
        url: "https://huggingface.co/csukuangfj/sherpa-onnx-medasr-ctc-en-int8-2025-12-25/resolve/780221e413159bd82fcbd728632213cdf1b2bc81/tokens.txt",
        path: "tokens.txt", size: 4712, sha256: String(repeating: "0", count: 64))
    let model = SpeechModel(id: "bad", name: "Bad", use: "", summary: "", credit: "", licenseURL: root, engine: .medASR, files: [file])
    let store = ModelStore(root: root)
    await #expect(throws: TranscribeError.self) { try await store.download(model) { _ in } }
    #expect(!store.isInstalled(model))
}

@Test func explainsUnreadableFile() async throws {
    let file = URL.temporaryDirectory.appending(path: "\(UUID().uuidString).mp3")
    try Data("not audio".utf8).write(to: file)
    defer { try? FileManager.default.removeItem(at: file) }
    await #expect(throws: TranscribeError.self) { try await AudioLoader.load(file) }
}

@Test func libraryKeepsEditsAndSurvivesADamagedFile() throws {
    let directory = URL.temporaryDirectory.appending(path: UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: directory) }
    let library = Library(directory: directory)
    #expect(try library.load().records.isEmpty)

    var transcript = Transcript(
        tokens: tokens("Any chest pain? None at all.", every: 1), activity: activity([1, 1, 1, 2, 2, 2]), duration: 6, dictation: false)
    transcript.turns[1].text = "Only on stairs."
    transcript.speakerNames[2] = "Mrs Okafor"
    let folder = Folder(name: "Cardiology")
    var record = Record(name: "Visit", folder: folder.id, transcript: transcript)
    try library.save([folder])
    try library.save(record)
    record.name = "Follow-up"
    try library.save(record)

    let loaded = try library.load()
    #expect(loaded.folders == [folder])
    #expect(loaded.records.map(\.name) == ["Follow-up"] && loaded.records[0].folder == folder.id)
    #expect(loaded.records[0].transcript.text(timestamps: false, speakers: true)
        == "Speaker 1: Any chest pain?\n\nMrs Okafor: Only on stairs.")
    #expect(record.matches("okafor STAIRS") && !record.matches("okafor ladder"))

    let damaged = directory.appending(path: "\(UUID().uuidString).json")
    try Data("{".utf8).write(to: damaged)
    #expect(try library.load().unreadable == 1)
    #expect(FileManager.default.fileExists(atPath: damaged.path))
    try library.delete(record.id)
    #expect(try library.load().records.isEmpty)
}

@Test func exportSkipsEmptiedParagraphs() {
    var transcript = Transcript(tokens: tokens("One. Two.", every: 1), activity: activity([1, 2]), duration: 2, dictation: false)
    transcript.turns[0].text = " "
    #expect(transcript.text(timestamps: false, speakers: false) == "Two.")
}

@Test func keepsWordsThatHaveNoTime() {
    let timed = [Token(text: "take", start: 5, end: 5.2), Token(text: "daily.", start: 6, end: 6.4)]
    let words = Transcript.words(from: Transcript.tokens(for: "take 5 µg daily.", timed: timed, from: 4))
    #expect(words.map(\.text) == ["take", "5", "µg", "daily."])
    #expect(words.map(\.start) == [5, 5.2, 5.2, 6])
}
