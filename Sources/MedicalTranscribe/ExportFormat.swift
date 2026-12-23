import AppKit
import TranscribeCore
import UniformTypeIdentifiers

enum ExportFormat: CaseIterable {
    case text, word

    var name: String { self == .text ? "Text" : "Word" }
    var type: UTType { self == .text ? .plainText : UTType("org.openxmlformats.wordprocessingml.document")! }

    @MainActor func data(_ record: Record, timestamps: Bool, speakers: Bool) throws -> Data {
        let body = record.transcript.text(timestamps: timestamps, speakers: speakers)
        guard self == .word else { return Data(body.utf8) }
        let page = NSMutableAttributedString(string: record.title + "\n", attributes: [.font: NSFont.boldSystemFont(ofSize: 18)])
        let date = record.created.formatted(date: .long, time: .shortened)
        page.append(NSAttributedString(string: "\(date)\n\n\(body)", attributes: [.font: NSFont.systemFont(ofSize: 12)]))
        return try page.data(
            from: NSRange(location: 0, length: page.length),
            documentAttributes: [.documentType: NSAttributedString.DocumentType.officeOpenXML, .title: record.title])
    }

    /// Adds a number rather than replacing a file that is already there.
    func unusedURL(for name: String, in folder: URL) -> URL {
        let name = name.components(separatedBy: CharacterSet(charactersIn: "/:")).joined(separator: "-")
        let names = sequence(first: 1) { $0 + 1 }.lazy.map { $0 == 1 ? name : "\(name) \($0)" }
        return names.map { folder.appending(path: $0).appendingPathExtension(for: type) }
            .first { !FileManager.default.fileExists(atPath: $0.path) }!
    }
}
