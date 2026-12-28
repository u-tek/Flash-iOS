// swift-tools-version: 6.2
// VoiceEngine: ZONOS3-Mini (Zyphra, model Apache 2.0, code MIT), a voice that talks rather than reads, ported to
// MLX Swift from Zyphra's own MLX version. It only needs MLX, so it also builds on Linux, where every
// part is compared with the original on the real model (tools/check/voice.sh).
import PackageDescription

let package = Package(
    name: "VoiceEngine",
    platforms: [.iOS(.v17), .macOS(.v14)],
    products: [.library(name: "VoiceEngine", targets: ["VoiceEngine"])],
    dependencies: [
        // same as ComfyEngine and LocalEngines, so the app resolves one MLX
        .package(url: "https://github.com/ml-explore/mlx-swift", .upToNextMinor(from: "0.33.1")),
    ],
    targets: [
        .target(name: "VoiceEngine", dependencies: [.product(name: "MLX", package: "mlx-swift"), .product(name: "MLXRandom", package: "mlx-swift")],
                swiftSettings: [.swiftLanguageMode(.v5)]),
        .testTarget(name: "VoiceEngineTests", dependencies: ["VoiceEngine"], swiftSettings: [.swiftLanguageMode(.v5)]),
    ]
)
