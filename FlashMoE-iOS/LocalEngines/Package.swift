// swift-tools-version: 6.2
// LocalEngines — on-device engines besides Flash-MoE: MLX (mlx-swift-lm, any
// supported Hugging Face MLX or safetensors model, text and vision) and
// llama.cpp (GGUF files). Plain types in and out; the app adapts them to its
// chat providers.
import PackageDescription

let package = Package(
    name: "LocalEngines",
    platforms: [.iOS(.v17), .macOS(.v14)],
    products: [.library(name: "LocalEngines", targets: ["LocalEngines"])],
    dependencies: [
        // the version mlx-swift-lm resolves; training needs its optimizers
        .package(url: "https://github.com/ml-explore/mlx-swift", .upToNextMinor(from: "0.33.1")),
        // FoundationModelsIntegration (default trait) needs a newer SDK; not used here
        .package(url: "https://github.com/ml-explore/mlx-swift-lm", .upToNextMinor(from: "3.33.0"), traits: []),
        .package(url: "https://github.com/huggingface/swift-transformers", .upToNextMinor(from: "1.3.0")),
        // the version swift-transformers resolves; renders GGUF chat templates with tools
        .package(url: "https://github.com/huggingface/swift-jinja.git", from: "2.0.0"),
        // the version swift-jinja resolves; keeps a tool's fields in order
        .package(url: "https://github.com/apple/swift-collections.git", from: "1.0.0"),
    ],
    targets: [
        // llama.cpp b13361 with tools/llama/*.patch (Dory 2.0), built and kept in this
        // repository's releases by .github/workflows/llama-engine.yml
        .binaryTarget(
            name: "llama",
            url: "https://github.com/u-tek/Flash-iOS/releases/download/llama-b13361-dory2/llama-b13361-dory2-xcframework.zip",
            checksum: "bce07960299e10423b3a2e9862730dd6a0a6bb6019ac548e57746239330be4cd"),
        .target(
            name: "LocalEngines",
            dependencies: [
                .product(name: "MLXLLM", package: "mlx-swift-lm"),
                .product(name: "MLXVLM", package: "mlx-swift-lm"),
                .product(name: "MLXLMCommon", package: "mlx-swift-lm"),
                .product(name: "MLX", package: "mlx-swift"),
                .product(name: "MLXNN", package: "mlx-swift"),
                .product(name: "MLXOptimizers", package: "mlx-swift"),
                .product(name: "Tokenizers", package: "swift-transformers"),
                .product(name: "Jinja", package: "swift-jinja"),
                .product(name: "OrderedCollections", package: "swift-collections"),
                "llama",
            ],
            swiftSettings: [.swiftLanguageMode(.v5)]),
        // real-model checks; skipped unless CI names the downloaded models
        .testTarget(
            name: "LocalEnginesTests",
            dependencies: ["LocalEngines"],
            swiftSettings: [.swiftLanguageMode(.v5)]),
    ]
)
