import CoreML
import FluidAudio
import Foundation

/// Runs speech recognition and speaker detection. Everything happens in this process; nothing is uploaded.
public actor Transcriber {
    private enum Loaded {
        case cohere([CoherePipeline.LoadedModels])
        case parakeet(neuralEngine: AsrManager, gpu: AsrManager)
        case onnx(Recognizer)
    }
    private enum LoadedSpeakers { case coreML(Nemotron3Models), onnx(SpeakerDetector) }

    private var speech: (id: String, engine: Loaded)?
    private var speakers: LoadedSpeakers?

    public init() {}

    /// Loads models ahead of time. The first load after a download is slow because macOS compiles the model for this Mac.
    public func prepare(_ model: SpeechModel, in directory: URL) async throws {
        switch model.engine {
        case .speakersCoreML, .speakersONNX: _ = try await loadSpeakers(model, directory)
        default: _ = try await loadSpeech(model, directory)
        }
    }

    public func unload() { speech = nil; speakers = nil }

    public func transcribe(
        _ url: URL, model: SpeechModel, in directory: URL, speakers: (model: SpeechModel, directory: URL)?,
        progress: @escaping @Sendable (Double) -> Void = { _ in }
    ) async throws -> Transcript {
        let clock = ContinuousClock(), begin = clock.now
        let samples = try await AudioLoader.load(url)
        #if arch(arm64)
        // Speech runs on the Neural Engine and speakers on the GPU, so they do not compete.
        async let activity = detectSpeakers(samples, speakers)
        let tokens = try await recognize(samples, model, directory, progress)
        let found = try await activity
        #else
        let found = try await detectSpeakers(samples, speakers)
        let tokens = try await recognize(samples, model, directory, progress)
        #endif
        try Task.checkCancellation()
        var transcript = Transcript(
            tokens: tokens, activity: found,
            duration: Double(samples.count) / Double(AudioLoader.sampleRate), dictation: model.engine == .medASR)
        transcript.processingTime = (clock.now - begin) / .seconds(1)
        return transcript
    }

    private func recognize(
        _ samples: [Float], _ model: SpeechModel, _ directory: URL, _ progress: @escaping @Sendable (Double) -> Void
    ) async throws -> [Token] {
        switch try await loadSpeech(model, directory) {
        case .cohere(let lanes):
            return try await Self.recognize(samples, lanes, progress)
        case .parakeet(let neuralEngine, let gpu):
            // Long recordings are shared between the Neural Engine and the GPU, which takes about a third off the wait.
            // The GPU gets less because speaker detection runs there first.
            guard samples.count > 20 * 60 * AudioLoader.sampleRate else {
                return try await Self.recognize(samples[...], with: neuralEngine, progress)
            }
            let cut = Chunker.quietPoint(in: samples, near: samples.count * 6 / 10)
            async let first = Self.recognize(samples[..<cut], with: neuralEngine, progress)
            async let second = Self.recognize(samples[cut...], with: gpu) { _ in }
            return try await first + second
        case .onnx(let recognizer):
            return try await Self.recognize(samples, with: recognizer, progress)
        }
    }

    private static func recognize(
        _ samples: [Float], _ lanes: [CoherePipeline.LoadedModels],
        _ progress: @escaping @Sendable (Double) -> Void
    ) async throws -> [Token] {
        // The model always processes 35 s at a time, so chunks close to that waste the least work.
        let chunks = Chunker.split(samples, minSeconds: 24, maxSeconds: 34.5)
        return try await withThrowingTaskGroup(of: (Int, [Token], CoherePipeline.LoadedModels).self) { group in
            var next = 0, done = 0, results = [[Token]](repeating: [], count: chunks.count)
            func start(on models: CoherePipeline.LoadedModels) {
                guard next < chunks.count else { return }
                let index = next
                next += 1
                group.addTask { (index, try await decode(samples, chunks[index], models), models) }
            }
            // Whichever processor finishes first takes the next chunk.
            for models in lanes { start(on: models) }
            for try await (index, tokens, models) in group {
                results[index] = tokens
                done += 1
                progress(Double(done) / Double(chunks.count))
                start(on: models)
            }
            return results.flatMap { $0 }
        }
    }

    private static func decode(
        _ samples: [Float], _ range: Range<Int>, _ models: CoherePipeline.LoadedModels
    ) async throws -> [Token] {
        try Task.checkCancellation()
        // Skips digital silence, where this kind of model could make up words.
        if CoherePipeline.isEffectivelySilent(samples[range]) { return [] }
        let result = try await CoherePipeline().transcribe(audio: Array(samples[range]), models: models)
        if result.cappedWindows > 0, range.count > 4 * AudioLoader.sampleRate {
            // Very fast speech ran past the model's length limit. Halves fit, and nothing is lost.
            let cut = Chunker.quietPoint(in: samples, near: (range.lowerBound + range.upperBound) / 2, within: range.count / 4)
            return try await decode(samples, range.lowerBound..<cut, models) + decode(samples, cut..<range.upperBound, models)
        }
        let offset = Double(range.lowerBound) / Double(AudioLoader.sampleRate)
        let timed = (result.wordTimings ?? []).map { Token(text: $0.word, start: offset + $0.startTime, end: offset + $0.endTime) }
        return Transcript.tokens(for: result.text, timed: timed, from: offset)
    }

    private static func recognize(
        _ samples: ArraySlice<Float>, with manager: AsrManager, _ progress: @escaping @Sendable (Double) -> Void
    ) async throws -> [Token] {
        // The decoder rejects clips under one second, so pad them with silence.
        let audio = Array(samples) + [Float](repeating: 0, count: max(0, AudioLoader.sampleRate - samples.count))
        let updates = await manager.transcriptionProgressStream
        let watcher = Task { for try await value in updates { progress(value) } }
        defer { watcher.cancel() }
        var state = TdtDecoderState.make(decoderLayers: await manager.decoderLayerCount)
        let result = try await manager.transcribe(audio, decoderState: &state)
        let offset = Double(samples.startIndex) / Double(AudioLoader.sampleRate)
        return (result.tokenTimings ?? []).map {
            Token(text: $0.token, start: offset + $0.startTime, end: offset + $0.endTime)
        }
    }

    private static func recognize(
        _ samples: [Float], with recognizer: Recognizer, _ progress: @escaping @Sendable (Double) -> Void
    ) async throws -> [Token] {
        let chunks = Chunker.split(samples)
        return try await withThrowingTaskGroup(of: (Int, [Token]).self) { group in
            for (index, range) in chunks.enumerated() {
                group.addTask {
                    try Task.checkCancellation()
                    return (index, recognizer.decode(samples[range]))
                }
            }
            var results = [[Token]](repeating: [], count: chunks.count), done = 0
            for try await (index, tokens) in group {
                results[index] = tokens
                done += 1
                progress(Double(done) / Double(chunks.count))
            }
            return results.flatMap { $0 }
        }
    }

    private func detectSpeakers(
        _ samples: [Float], _ source: (model: SpeechModel, directory: URL)?
    ) async throws -> SpeakerActivity? {
        guard let source else { return nil }
        switch try await loadSpeakers(source.model, source.directory) {
        case .coreML(let models):
            nonisolated(unsafe) let models = models
            return try await Task.detached(priority: .userInitiated) {
                let (probabilities, count) = try Nemotron3Diarizer(config: .offline, models: models).processComplete(samples)
                return SpeakerActivity(frames: (0..<count).map { frame in
                    (0..<8).reduce(UInt8(0)) { probabilities[frame * 8 + $1] > 0.5 ? $0 | 1 << $1 : $0 }
                })
            }.value
        case .onnx(let detector):
            return try await Task(priority: .userInitiated) { () in try detector.activity(samples) }.value
        }
    }

    private func loadSpeech(_ model: SpeechModel, _ directory: URL) async throws -> Loaded {
        if let speech, speech.id == model.id { return speech.engine }
        speech = nil  // frees the previous model before loading the next
        let engine: Loaded
        if model.engine == .cohereCoreML {
            // Nearly all the time goes to the decoder, which writes one word piece at a time. Each lane works on its own
            // chunk, and spreading lanes over every processor is over twice as fast as using the Neural Engine alone.
            let load = { (encoder: MLComputeUnits, decoder: MLComputeUnits) in
                try await CoherePipeline.loadModels(
                    encoderDir: directory, decoderDir: directory, vocabDir: directory, model: .transcribe2Nano,
                    decoderVariant: .v5Int8, encoderComputeUnits: encoder, decoderComputeUnits: decoder)
            }
            do {
                let cpu = try await load(.cpuAndNeuralEngine, .cpuOnly)
                let gpu = try await load(.cpuAndNeuralEngine, .cpuAndGPU)
                let neuralEngine = try await load(.cpuAndNeuralEngine, .cpuAndNeuralEngine)
                engine = .cohere([cpu, gpu, neuralEngine, cpu, cpu, gpu, neuralEngine, cpu])
            } catch { throw TranscribeError.modelLoad(model.name) }
        } else if model.engine == .parakeetCoreML {
            do {
                let neuralEngine = AsrManager(), gpu = AsrManager()
                try await neuralEngine.loadModels(AsrModels.loadLocal(from: directory, version: .ultra))
                try await gpu.loadModels(
                    AsrModels.loadLocal(from: directory, version: .ultra, encoderComputeUnits: .cpuAndGPU))
                engine = .parakeet(neuralEngine: neuralEngine, gpu: gpu)
            } catch { throw TranscribeError.modelLoad(model.name) }
        } else {
            engine = .onnx(try Recognizer(model: model, directory: directory))
        }
        speech = (model.id, engine)
        return engine
    }

    private func loadSpeakers(_ model: SpeechModel, _ directory: URL) async throws -> LoadedSpeakers {
        if let speakers { return speakers }
        let engine: LoadedSpeakers
        if model.engine == .speakersCoreML {
            do { engine = .coreML(try await Nemotron3Models.load(config: .offline, directory: directory)) }
            catch { throw TranscribeError.modelLoad(model.name) }
        } else {
            engine = .onnx(try SpeakerDetector(directory: directory))
        }
        speakers = engine
        return engine
    }
}
