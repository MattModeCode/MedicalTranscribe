import AVFoundation

public enum AudioLoader {
    public static let sampleRate = 16_000

    /// Decodes any audio or video file macOS can read into 16 kHz mono samples.
    public static func load(_ url: URL) async throws -> [Float] {
        do { return try await decode(url) } catch {
            try Task.checkCancellation()
            // AVFoundation's own messages ("Operation Stopped") do not help anyone.
            throw TranscribeError.noAudio
        }
    }

    private static func decode(_ url: URL) async throws -> [Float] {
        let asset = AVURLAsset(url: url)
        guard let track = try await asset.loadTracks(withMediaType: .audio).first else {
            throw TranscribeError.noAudio
        }
        let duration = try await asset.load(.duration).seconds
        let reader = try AVAssetReader(asset: asset)
        let output = AVAssetReaderTrackOutput(track: track, outputSettings: [
            AVFormatIDKey: kAudioFormatLinearPCM,
            AVSampleRateKey: sampleRate,
            AVNumberOfChannelsKey: 1,
            AVLinearPCMBitDepthKey: 32,
            AVLinearPCMIsFloatKey: true,
            AVLinearPCMIsBigEndianKey: false,
            AVLinearPCMIsNonInterleaved: false,
        ])
        output.alwaysCopiesSampleData = false
        reader.add(output)
        guard reader.startReading() else { throw reader.error ?? TranscribeError.noAudio }

        var samples: [Float] = []
        if duration.isFinite { samples.reserveCapacity(Int(duration * Double(sampleRate)) + sampleRate) }
        while let buffer = output.copyNextSampleBuffer() {
            try Task.checkCancellation()
            guard let block = CMSampleBufferGetDataBuffer(buffer) else { continue }
            let count = CMBlockBufferGetDataLength(block) / MemoryLayout<Float>.size
            let start = samples.count
            samples.append(contentsOf: repeatElement(0, count: count))
            samples.withUnsafeMutableBytes { raw in
                _ = CMBlockBufferCopyDataBytes(
                    block, atOffset: 0, dataLength: count * MemoryLayout<Float>.size,
                    destination: raw.baseAddress! + start * MemoryLayout<Float>.size)
            }
        }
        // A reader that stops early must not pass for a complete recording.
        if reader.status == .failed { throw reader.error ?? TranscribeError.noAudio }
        guard !samples.isEmpty else { throw TranscribeError.noAudio }
        return samples
    }
}

public enum TranscribeError: LocalizedError {
    case noAudio, speakersFailed, modelLoad(String), badDownload(String), noSpace(needed: Int64)

    public var errorDescription: String? {
        switch self {
        case .noAudio: "This file could not be read as audio. It may be damaged or in a format macOS does not support."
        case .speakersFailed: "Speaker detection failed on this recording. Try again, or turn it off in Models."
        case .modelLoad(let name): "\(name) could not be loaded. Delete it in Models and download it again."
        case .badDownload(let file): "\(file) did not download correctly. Try again."
        case .noSpace(let needed):
            "There is not enough free disk space. This model needs \(needed.formatted(.byteCount(style: .file)))."
        }
    }
}
