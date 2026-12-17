// swift-tools-version: 6.2
// ComfyEngine — ComfyUI's image models, ported to MLX Swift so they run on the
// phone's GPU: Z-Image Turbo (Lumina 2 NextDiT + Qwen3-4B text encoder) and
// MOSS-Image (+ Qwen3.5-9B text encoder), the Flux / Flux 2 VAEs, and ComfyUI's
// flow-matching samplers and schedulers. The nodes register on ComfyKit, so the
// official ComfyUI frontend drives them.
//
// Every model is checked against ComfyUI's own PyTorch code on tiny random
// weights in CI (.github/workflows/comfyengine-test.yml).
import PackageDescription

let package = Package(
    name: "ComfyEngine",
    platforms: [.iOS(.v17), .macOS(.v14)],
    products: [.library(name: "ComfyEngine", targets: ["ComfyEngine"])],
    dependencies: [
        .package(path: "../ComfyKit"),
        // same minor as mlx-swift-lm 3.33 (LocalEngines), so the app resolves one MLX
        .package(url: "https://github.com/ml-explore/mlx-swift", .upToNextMinor(from: "0.33.1")),
        .package(url: "https://github.com/huggingface/swift-transformers", .upToNextMinor(from: "1.3.0")),
    ],
    targets: [
        .target(
            name: "ComfyEngine",
            dependencies: [
                .product(name: "ComfyKit", package: "ComfyKit"),
                .product(name: "MLX", package: "mlx-swift"),
                .product(name: "Tokenizers", package: "swift-transformers"),
            ],
            swiftSettings: [.swiftLanguageMode(.v5)]),
        .testTarget(
            name: "ComfyEngineTests",
            dependencies: ["ComfyEngine", .product(name: "ComfyKit", package: "ComfyKit")],
            swiftSettings: [.swiftLanguageMode(.v5)]),
    ]
)
