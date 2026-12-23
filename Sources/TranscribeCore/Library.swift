import Foundation

/// A saved transcript.
public struct Record: Codable, Identifiable, Sendable {
    public let id: UUID
    public var name: String
    public var folder: Folder.ID?
    public let created: Date
    public var transcript: Transcript

    /// The name, or a stand-in when it has been cleared.
    public var title: String { name.allSatisfy(\.isWhitespace) ? "Untitled" : name }

    public init(name: String, folder: Folder.ID?, transcript: Transcript) {
        (id, created) = (UUID(), Date())
        (self.name, self.folder, self.transcript) = (name, folder, transcript)
    }

    /// True when every word of the search appears somewhere in the name or the text.
    public func matches(_ search: String) -> Bool {
        search.split(separator: " ").allSatisfy { word in
            name.localizedStandardContains(word)
                || transcript.speakerNames.values.contains { $0.localizedStandardContains(word) }
                || transcript.turns.contains { $0.text.localizedStandardContains(word) }
        }
    }
}

public struct Folder: Codable, Identifiable, Hashable, Sendable {
    public let id: UUID
    public var name: String
    public init(name: String) { (id, self.name) = (UUID(), name) }
}

/// Saved transcripts on disk: one JSON file each, plus a list of folders.
public struct Library: Sendable {
    let directory: URL
    private var folderList: URL { directory.appending(path: "folders.json") }

    public init(directory: URL = .applicationSupportDirectory.appending(path: "MedicalTranscribe/Transcripts")) {
        self.directory = directory
    }

    /// Newest first. Files that cannot be read are left where they are and counted.
    public func load() throws -> (records: [Record], folders: [Folder], unreadable: Int) {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let files = try FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)
            .filter { $0.pathExtension == "json" && $0.lastPathComponent != folderList.lastPathComponent }
        let records = files.compactMap { try? JSONDecoder().decode(Record.self, from: Data(contentsOf: $0)) }
        var unreadable = files.count - records.count
        var folders: [Folder] = []
        if FileManager.default.fileExists(atPath: folderList.path) {
            do { folders = try JSONDecoder().decode([Folder].self, from: Data(contentsOf: folderList)) }
            catch {
                // Set aside, so the next save does not overwrite it.
                try? FileManager.default.moveItem(at: folderList, to: directory.appending(path: "folders \(UUID()).damaged"))
                unreadable += 1
            }
        }
        return (records.sorted { $0.created > $1.created }, folders, unreadable)
    }

    public func save(_ record: Record) throws {
        try JSONEncoder().encode(record).write(to: file(record.id), options: .atomic)
    }

    public func save(_ folders: [Folder]) throws {
        try JSONEncoder().encode(folders).write(to: folderList, options: .atomic)
    }

    public func delete(_ id: Record.ID) throws { try FileManager.default.removeItem(at: file(id)) }

    private func file(_ id: UUID) -> URL { directory.appending(path: "\(id).json") }
}
