// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "MedicalTranscribe",
    platforms: [.macOS(.v14)],
    dependencies: [
        .package(url: "https://github.com/FluidInference/FluidAudio.git", exact: "0.18.8", traits: ["Diarizer"]),
    ],
    targets: [
        // Built by scripts/fetch-runtime.sh
        .binaryTarget(name: "SherpaOnnx", path: "Vendor/SherpaOnnx.xcframework"),
        .target(name: "TranscribeCore", dependencies: ["SherpaOnnx", .product(name: "FluidAudio", package: "FluidAudio")]),
        .executableTarget(name: "MedicalTranscribe", dependencies: ["TranscribeCore"]),
        // Runs the same engine from the command line, for benchmarks and end-to-end checks.
        .executableTarget(name: "mt-cli", dependencies: ["TranscribeCore"]),
        .testTarget(name: "TranscribeCoreTests", dependencies: ["TranscribeCore", "MedicalTranscribe"]),
    ],
    swiftLanguageModes: [.v5]
)
