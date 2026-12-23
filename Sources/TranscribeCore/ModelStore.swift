import CryptoKit
import Foundation

/// Downloads models, checks them against their pinned hashes and keeps them in one folder.
public struct ModelStore: Sendable {
    public let root: URL

    public init(root: URL = .applicationSupportDirectory.appending(path: "MedicalTranscribe/Models")) {
        self.root = root
    }

    public func directory(for model: SpeechModel) -> URL { root.appending(path: model.id) }

    /// A model folder only gets its final name once every file has been verified.
    public func isInstalled(_ model: SpeechModel) -> Bool {
        FileManager.default.fileExists(atPath: directory(for: model).path)
    }

    public func delete(_ model: SpeechModel) throws { try FileManager.default.removeItem(at: directory(for: model)) }

    public func download(_ model: SpeechModel, progress: @escaping @Sendable (Double) -> Void) async throws {
        let files = FileManager.default
        try files.createDirectory(at: root, withIntermediateDirectories: true)
        // Archives need room for both the download and the unpacked copy.
        let needed = model.downloadSize * (model.files.contains(where: \.isArchive) ? 3 : 1) + 200_000_000
        let free = try root.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey])
            .volumeAvailableCapacityForImportantUsage ?? .max
        guard free > needed else { throw TranscribeError.noSpace(needed: needed) }

        // Files that were verified before an interruption are kept, so a retry continues from there.
        // shortcut: an interrupted file restarts from zero, add resume data if large downloads fail often.
        let staging = root.appending(path: model.id + ".partial")
        try files.createDirectory(at: staging, withIntermediateDirectories: true)
        let total = Double(model.downloadSize)
        var finished: Int64 = 0
        for file in model.files {
            let destination = staging.appending(path: file.path)
            if try !files.fileExists(atPath: destination.path) || Self.sha256(destination) != file.sha256 {
                let before = Double(finished)
                let temporary = try await Self.fetch(URL(string: file.url)!) { progress((before + Double($0)) / total) }
                defer { try? files.removeItem(at: temporary) }
                guard try Self.sha256(temporary) == file.sha256 else {
                    throw TranscribeError.badDownload(destination.lastPathComponent)
                }
                try files.createDirectory(at: destination.deletingLastPathComponent(), withIntermediateDirectories: true)
                try? files.removeItem(at: destination)
                try files.moveItem(at: temporary, to: destination)
            }
            finished += file.size
            progress(Double(finished) / total)
        }
        for file in model.files where file.isArchive {
            let archive = staging.appending(path: file.path)
            try Self.unpack(archive, into: staging)
            try files.removeItem(at: archive)
        }
        try Task.checkCancellation()
        try? files.removeItem(at: directory(for: model))
        try files.moveItem(at: staging, to: directory(for: model))
    }

    private static func fetch(_ url: URL, received: @escaping @Sendable (Int64) -> Void) async throws -> URL {
        let delegate = DownloadProgress(received)
        let (location, response) = try await URLSession.shared.download(from: url, delegate: delegate)
        guard (response as? HTTPURLResponse)?.statusCode == 200 else {
            try? FileManager.default.removeItem(at: location)
            throw TranscribeError.badDownload(url.lastPathComponent)
        }
        return location
    }

    static func sha256(_ url: URL) throws -> String {
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        var hash = SHA256()
        while try autoreleasepool(invoking: {
            guard let data = try handle.read(upToCount: 1 << 22), !data.isEmpty else { return false }
            hash.update(data: data)
            return true
        }) {}
        return hash.finalize().map { String(format: "%02x", $0) }.joined()
    }

    private static func unpack(_ archive: URL, into directory: URL) throws {
        // Drops folder names, because archives nest their files at different depths.
        let tar = Process()
        tar.executableURL = URL(filePath: "/usr/bin/tar")
        tar.arguments = ["-xjf", archive.path, "-C", directory.path, "--exclude", "test_wavs", "-s", "|^.*/||"]
        try tar.run()
        tar.waitUntilExit()
        guard tar.terminationStatus == 0 else { throw TranscribeError.badDownload(archive.lastPathComponent) }
    }
}

private final class DownloadProgress: NSObject, URLSessionTaskDelegate, Sendable {
    private let received: @Sendable (Int64) -> Void
    init(_ received: @escaping @Sendable (Int64) -> Void) { self.received = received }

    func urlSession(_ session: URLSession, didCreateTask task: URLSessionTask) {
        // Async downloads do not call the byte-count delegate method, so watch the task itself.
        Task { [received] in
            while task.state != .completed {
                received(task.countOfBytesReceived)
                try? await Task.sleep(for: .milliseconds(200))
            }
        }
    }
}
