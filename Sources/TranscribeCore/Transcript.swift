import Foundation

struct Token: Sendable { var text: String; var start: Double; var end: Double? = nil }

struct Word: Equatable, Sendable {
    var text: String
    var start: Double, end: Double
    var startsParagraph = false
    var speaker: Int?
}

/// Who is speaking in each 10 ms frame, one bit per speaker.
struct SpeakerActivity: Sendable {
    static let framesPerSecond = 100.0
    var frames: [UInt8]
}

public struct Transcript: Codable, Sendable {
    public struct Turn: Codable, Identifiable, Sendable {
        public let id: Int
        /// Numbered from 1 in order of first appearance. Nil when speakers were not detected.
        public var speaker: Int?
        public let start: Double
        public var text: String
    }

    public var turns: [Turn]
    public var speakerNames: [Int: String] = [:]
    public let duration: Double
    public internal(set) var processingTime: Double = 0
    /// Speaker numbers in order.
    public var speakers: [Int] { Set(turns.compactMap(\.speaker)).union(speakerNames.keys).sorted() }
    public func name(of speaker: Int) -> String { speakerNames[speaker] ?? "Speaker \(speaker)" }

    public func text(timestamps: Bool, speakers: Bool) -> String {
        let speakers = speakers && self.speakers.count > 1
        return turns.filter { !$0.text.allSatisfy(\.isWhitespace) }.map { turn in
            var line = timestamps ? "[\(Self.clock(turn.start, in: duration))] " : ""
            if speakers, let speaker = turn.speaker { line += "\(name(of: speaker)): " }
            return line + turn.text
        }.joined(separator: "\n\n")
    }

    /// 04:09, or 1:04:09 when the recording runs past an hour.
    public static func clock(_ seconds: Double, in duration: Double) -> String {
        let s = Int(seconds)
        return duration >= 3600
            ? String(format: "%d:%02d:%02d", s / 3600, s / 60 % 60, s % 60)
            : String(format: "%02d:%02d", s / 60, s % 60)
    }
}

// MARK: - Building a transcript

extension Transcript {
    init(tokens: [Token], activity: SpeakerActivity?, duration: Double, dictation: Bool) {
        var words = Self.words(from: tokens)
        if dictation { words = Self.applyDictation(words) }
        if let activity { Self.assignSpeakers(&words, activity) }
        self.init(turns: Self.turns(from: words), duration: duration)
    }

    /// One token per word of `text`. A word the model gave no time for takes the end of the word before it,
    /// so nothing that was said goes missing. `timed` holds the timed words in text order.
    static func tokens(for text: String, timed: [Token], from start: Double) -> [Token] {
        var timed = timed[...], last = start
        return text.split(whereSeparator: \.isWhitespace).map { word in
            var token = Token(text: " " + word, start: last, end: last)
            if let match = timed.first, match.text == word {
                (token.start, token.end) = (match.start, match.end)
                timed.removeFirst()
            }
            last = token.end ?? token.start
            return token
        }
    }

    static func words(from tokens: [Token]) -> [Word] {
        var words: [Word] = []
        for token in tokens {
            let text = token.text.replacingOccurrences(of: "\u{2581}", with: " ")
            let piece = text.trimmingCharacters(in: .whitespaces)
            // Models without token durations report only starts. 0.2 s is a typical short word piece.
            let end = token.end ?? token.start + 0.2
            if words.isEmpty || text.hasPrefix(" ") {
                words.append(Word(text: piece, start: token.start, end: end))
            } else {
                words[words.count - 1].text += piece
                words[words.count - 1].end = max(end, words[words.count - 1].end)
            }
        }
        for i in words.indices.dropLast() { words[i].end = max(words[i].start, min(words[i].end, words[i + 1].start)) }
        return words.filter { !$0.text.isEmpty }
    }

    /// MedASR writes spoken punctuation as `{period}` and report headings as `[FINDINGS]`.
    static func applyDictation(_ words: [Word]) -> [Word] {
        let marks = ["period": ".", "comma": ",", "colon": ":", "semicolon": ";", "question mark": "?",
                     "exclamation mark": "!", "exclamation point": "!", "full stop": "."]
        // Rejoin tags that contain spaces, such as `{new paragraph}`.
        var joined: [Word] = []
        for word in words {
            if let last = joined.last?.text,
               (last.hasPrefix("{") && !last.contains("}")) || (last.hasPrefix("[") && !last.contains("]")) {
                joined[joined.count - 1].text += " " + word.text
                joined[joined.count - 1].end = word.end
            } else {
                joined.append(word)
            }
        }
        var result: [Word] = [], breakNext = false
        for var word in joined {
            if word.text.hasPrefix("{"), let close = word.text.firstIndex(of: "}") {
                let tag = word.text[word.text.index(after: word.text.startIndex)..<close].lowercased()
                if tag == "new paragraph" || tag == "new line" { breakNext = true; continue }
                if let mark = marks[tag] {
                    // A heading already ends in a colon.
                    if let last = result.indices.last, !(mark == ":" && result[last].text.hasSuffix(":")) {
                        result[last].text += mark
                    }
                    continue
                }
                word.text = tag
            } else if word.text.hasPrefix("["), word.text.hasSuffix("]") {
                let heading = word.text.dropFirst().dropLast()
                if heading == heading.uppercased() {
                    word.text = heading + ":"
                    breakNext = true
                }
            }
            word.startsParagraph = breakNext && !result.isEmpty
            breakNext = false
            result.append(word)
        }
        return result
    }

    static func assignSpeakers(_ words: inout [Word], _ activity: SpeakerActivity) {
        let frames = activity.frames
        guard !frames.isEmpty else { return }
        var previous: Int?
        for i in words.indices {
            let first = min(Int(words[i].start * SpeakerActivity.framesPerSecond), frames.count - 1)
            let last = min(max(first, Int(words[i].end * SpeakerActivity.framesPerSecond)), frames.count - 1)
            var counts = [Int](repeating: 0, count: 8)
            // Widen the search up to 1 s each way when the word falls in a gap between detected speech.
            for margin in [0, 10, 30, 100] {
                for frame in frames[max(0, first - margin)...min(frames.count - 1, last + margin)] where frame != 0 {
                    for speaker in 0..<8 where frame & (1 << speaker) != 0 { counts[speaker] += 1 }
                }
                if counts.contains(where: { $0 > 0 }) { break }
            }
            let most = counts.max()!
            // When people talk over each other, stay with whoever was already speaking.
            if let previous, counts[previous] == most {} else if most > 0 { previous = counts.firstIndex(of: most) }
            words[i].speaker = previous
        }
        smooth(&words)
        var order: [Int: Int] = [:]
        for i in words.indices {
            guard let speaker = words[i].speaker else { continue }
            order[speaker] = order[speaker] ?? order.count + 1
            words[i].speaker = order[speaker]
        }
    }

    /// Word times are only good to about 0.1 s, so a word next to a change of speaker can land on the wrong side.
    private static func smooth(_ words: inout [Word]) {
        var start = 0
        while start < words.count {
            var end = start + 1
            while end < words.count, words[end].speaker == words[start].speaker { end += 1 }
            if start > 0, end < words.count, end - start <= 2, words[start - 1].speaker == words[end].speaker,
               !words[start - 1].endsSentence, !words[end - 1].endsSentence {
                // A word or two in the middle of someone else's sentence.
                for i in start..<end { words[i].speaker = words[start - 1].speaker }
            } else if end < words.count, !words[end - 1].endsSentence {
                // The first word or two of a sentence that the next speaker carries on.
                let opening = (start..<end).suffix(3).last { $0 > 0 && words[$0 - 1].endsSentence }
                if let opening, end - opening <= 2 {
                    for i in opening..<end { words[i].speaker = words[end].speaker }
                }
            }
            start = end
        }
    }

    static func turns(from words: [Word]) -> [Turn] {
        var turns: [Turn] = []
        var previous: Word?
        for word in words {
            let continues = previous.map {
                $0.speaker == word.speaker && !word.startsParagraph
                    // Long monologues break at a sentence end so timestamps stay useful.
                    && !($0.endsSentence && word.start - turns[turns.count - 1].start > 30)
            } ?? false
            if continues {
                turns[turns.count - 1].text += " " + word.text
            } else {
                turns.append(Turn(id: turns.count, speaker: word.speaker, start: word.start, text: word.text))
            }
            previous = word
        }
        return turns
    }
}

private extension Word {
    var endsSentence: Bool { text.last.map { ".?!".contains($0) } ?? false }
}
