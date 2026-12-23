import Foundation
import SherpaOnnx

/// Keeps C strings alive for the duration of one sherpa-onnx create call, which copies them.
final class CStrings {
    private var pointers: [UnsafeMutablePointer<CChar>] = []
    func callAsFunction(_ string: String) -> UnsafePointer<CChar> {
        let pointer = strdup(string)!
        pointers.append(pointer)
        return UnsafePointer(pointer)
    }
    deinit { pointers.forEach { free($0) } }
}

/// One loaded speech model. ONNX Runtime sessions may be run from several threads at once.
final class Recognizer: @unchecked Sendable {
    private let handle: OpaquePointer

    init(model: SpeechModel, directory: URL) throws {
        let c = CStrings()
        let path = { (file: String) in c(directory.appending(path: file).path) }
        var config = SherpaOnnxOfflineRecognizerConfig()
        config.feat_config.sample_rate = Int32(AudioLoader.sampleRate)
        config.feat_config.feature_dim = model.engine == .medASR ? 128 : 80
        config.model_config.tokens = path("tokens.txt")
        config.model_config.num_threads = 1  // chunks run in parallel instead
        config.model_config.provider = c("cpu")
        config.decoding_method = c("greedy_search")
        switch model.engine {
        case .medASR:
            config.model_config.medasr.model = path("model.int8.onnx")
        default:
            config.model_config.transducer.encoder = path("encoder.int8.onnx")
            config.model_config.transducer.decoder = path("decoder.int8.onnx")
            config.model_config.transducer.joiner = path("joiner.int8.onnx")
            config.model_config.model_type = c("nemo_transducer")
        }
        guard let handle = withExtendedLifetime(c, { SherpaOnnxCreateOfflineRecognizer(&config) }) else {
            throw TranscribeError.modelLoad(model.name)
        }
        self.handle = handle
    }

    deinit { SherpaOnnxDestroyOfflineRecognizer(handle) }

    func decode(_ samples: ArraySlice<Float>) -> [Token] {
        let offset = Double(samples.startIndex) / Double(AudioLoader.sampleRate)
        guard let stream = SherpaOnnxCreateOfflineStream(handle) else { return [] }
        defer { SherpaOnnxDestroyOfflineStream(stream) }
        samples.withUnsafeBufferPointer {
            SherpaOnnxAcceptWaveformOffline(stream, Int32(AudioLoader.sampleRate), $0.baseAddress, Int32($0.count))
        }
        SherpaOnnxDecodeOfflineStream(handle, stream)
        guard let result = SherpaOnnxGetOfflineStreamResult(stream) else { return [] }
        defer { SherpaOnnxDestroyOfflineRecognizerResult(result) }
        let r = result.pointee
        guard let tokens = r.tokens_arr, let times = r.timestamps else { return [] }
        return (0..<Int(r.count)).map { Token(text: String(cString: tokens[$0]!), start: offset + Double(times[$0])) }
    }
}

/// Nemotron 3 on the CPU, for Macs without a Neural Engine.
final class SpeakerDetector: @unchecked Sendable {
    private let handle: OpaquePointer

    init(directory: URL) throws {
        let c = CStrings()
        var config = SherpaOnnxOnlineSpeakerDiarizationConfig()
        config.model = c(directory.appending(path: "nemotron-3-diarization.int8.onnx").path)
        config.chunk_size_ms = 27_200  // the largest window: fastest and most accurate for whole files
        // Physical cores: a second thread per core slows this model down on Intel.
        config.num_threads = Int32(max(1, ProcessInfo.processInfo.activeProcessorCount / 2))
        config.provider = c("cpu")
        guard let handle = withExtendedLifetime(c, { SherpaOnnxCreateOnlineSpeakerDiarization(&config) }) else {
            throw TranscribeError.modelLoad("Speaker detection")
        }
        self.handle = handle
    }

    deinit { SherpaOnnxDestroyOnlineSpeakerDiarization(handle) }

    func activity(_ samples: [Float]) throws -> SpeakerActivity {
        guard let stream = SherpaOnnxOnlineSpeakerDiarizationCreateStream(handle) else {
            throw TranscribeError.modelLoad("Speaker detection")
        }
        defer { SherpaOnnxDestroyOnlineStream(stream) }
        SherpaOnnxOnlineStreamAcceptWaveform(stream, Int32(AudioLoader.sampleRate), samples, Int32(samples.count))
        SherpaOnnxOnlineStreamInputFinished(stream)
        var frames: [UInt8] = []
        while SherpaOnnxOnlineSpeakerDiarizationIsReady(handle, stream) == 1 {
            try Task.checkCancellation()
            guard SherpaOnnxOnlineSpeakerDiarizationDecodeStream(handle, stream) == 1 else { throw TranscribeError.speakersFailed }
            var result = SherpaOnnxOnlineSpeakerDiarizationResult()
            guard SherpaOnnxOnlineSpeakerDiarizationGetResult(handle, stream, &result) == 1, result.num_frames > 0 else { continue }
            // Eight speaker slots fit in one byte per 10 ms frame, the same layout SpeakerActivity uses.
            precondition(result.num_speaker_slots == 8)
            frames += UnsafeBufferPointer(start: result.speaker_activity, count: Int(result.num_frames))
        }
        return SpeakerActivity(frames: frames)
    }
}
