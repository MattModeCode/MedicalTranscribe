import Foundation

public struct ModelFile: Sendable {
    let url: String, path: String, size: Int64, sha256: String
    var isArchive: Bool { path.hasSuffix(".tar.bz2") }
}

public struct SpeechModel: Identifiable, Sendable {
    enum Engine { case cohereCoreML, parakeetCoreML, parakeetONNX, medASR, speakersCoreML, speakersONNX }

    public let id: String
    public let name: String
    /// What to pick it for, shown in menus.
    public let use: String
    public let summary: String
    public let credit: String
    public let licenseURL: URL
    let engine: Engine
    let files: [ModelFile]

    public var downloadSize: Int64 { files.reduce(0) { $0 + $1.size } }
}

extension SpeechModel {
    // Processor-specific models have their own ids, so moving to a new Mac does not reuse files it cannot run.

    /// Models that suit this Mac's processor. The first is the recommended one.
    public static let speech: [SpeechModel] = {
        #if arch(arm64)
        [cohereNano, parakeetUltra, medASR]
        #else
        [parakeetCompact, parakeetUltra, medASR]
        #endif
    }()

    public static let speakers: SpeechModel = {
        #if arch(arm64)
        let id = "nemotron-3-diarization", engine = Engine.speakersCoreML, files = Files.nemotronCoreML
        #else
        let id = "nemotron-3-diarization-onnx", engine = Engine.speakersONNX, files = Files.nemotronONNX
        #endif
        return SpeechModel(
            id: id, name: "Speaker detection", use: "Speakers",
            summary: "Tells voices apart, up to eight people.",
            credit: "Nemotron 3 Diarization by NVIDIA, OpenMDW 1.1",
            licenseURL: URL(string: "https://huggingface.co/nvidia/Nemotron-3-Diarization")!,
            engine: engine, files: files)
    }()

    #if arch(arm64)
    private static let cohereNano = SpeechModel(
        id: "cohere-transcribe-2-nano", name: "Cohere Transcribe 2.0 Nano", use: "Conversation",
        summary: "Most accurate for visits and interviews.",
        credit: "Cohere Transcribe 2.0 Nano by Cohere Labs, Apache 2.0",
        licenseURL: URL(string: "https://huggingface.co/CohereLabs/cohere-transcribe-2.0-nano")!,
        engine: .cohereCoreML, files: Files.cohereNano)
    #endif

    private static let parakeetUltra: SpeechModel = {
        #if arch(arm64)
        let id = "parakeet-ultra", engine = Engine.parakeetCoreML, files = Files.parakeetUltra
        let use = "Conversation, fastest", summary = "Quickest for visits and interviews, but makes more mistakes."
        #else
        let id = "parakeet-ultra-onnx", engine = Engine.parakeetONNX, files = Files.parakeetUltraONNX
        let use = "Conversation", summary = "More accurate for visits and interviews, but several times slower on Intel."
        #endif
        return SpeechModel(
            id: id, name: "Parakeet Ultra", use: use, summary: summary,
            credit: "Parakeet by NVIDIA, Ultra by Moondream, CC BY 4.0",
            licenseURL: URL(string: "https://huggingface.co/moondream/parakeet-ultra")!,
            engine: engine, files: files)
    }()

    private static let parakeetCompact = SpeechModel(
        id: "parakeet-compact", name: "Parakeet Compact", use: "Conversation, fast",
        summary: "Best for visits and interviews on Intel. Small and quick.",
        credit: "Parakeet TDT-CTC 110M by NVIDIA, CC BY 4.0",
        licenseURL: URL(string: "https://huggingface.co/nvidia/parakeet-tdt_ctc-110m")!,
        engine: .parakeetONNX, files: Files.parakeetCompact)

    private static let medASR = SpeechModel(
        id: "medasr", name: "MedASR", use: "Dictation",
        summary: "Best for one clinician dictating notes. Knows medical terms and spoken punctuation. Not for conversations.",
        credit: "MedASR by Google. HAI-DEF is provided under and subject to the Health AI Developer Foundations Terms of Use",
        licenseURL: URL(string: "https://developers.google.com/health-ai-developer-foundations/terms")!,
        engine: .medASR, files: Files.medASR)
}
