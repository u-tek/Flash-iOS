// swift-tools-version: 6.0
// ComfyKit — the parts of ComfyUI's server that aren't PyTorch: its HTTP and
// WebSocket API (what the official ComfyUI frontend talks to), the prompt queue,
// history and jobs, the workflow executor with ComfyUI's caching, node
// definitions (object_info) and the input/output/models folders. The image
// models themselves plug in as node implementations (ComfyEngine, MLX).
//
// Builds on Linux too: CI runs the server there with stand-in nodes and drives
// the real frontend in a headless browser (.github/workflows/comfykit-test.yml).
import PackageDescription

let package = Package(
    name: "ComfyKit",
    platforms: [.iOS(.v17), .macOS(.v14)],
    products: [.library(name: "ComfyKit", targets: ["ComfyKit"])],
    dependencies: [
        .package(url: "https://github.com/apple/swift-nio", from: "2.81.0"),
    ],
    targets: [
        .target(
            name: "ComfyKit",
            dependencies: [
                .product(name: "NIOCore", package: "swift-nio"),
                .product(name: "NIOPosix", package: "swift-nio"),
                .product(name: "NIOHTTP1", package: "swift-nio"),
                .product(name: "NIOWebSocket", package: "swift-nio"),
            ],
            resources: [.copy("Resources/object_info.json"), .copy("Resources/default_workflow.json"), .copy("Resources/zimage_workflow.json"), .copy("Resources/moss_workflow.json"), .copy("Resources/klein_workflow.json")],
            swiftSettings: [.swiftLanguageMode(.v5)]),
        // `swift run comfy-dev-server <frontend dir> <data dir> [port]`: the server with
        // stand-in nodes that draw a gradient (for testing the frontend without a GPU)
        .executableTarget(name: "comfy-dev-server", dependencies: ["ComfyKit"],
                          swiftSettings: [.swiftLanguageMode(.v5)]),
        .testTarget(name: "ComfyKitTests", dependencies: ["ComfyKit"],
                    swiftSettings: [.swiftLanguageMode(.v5)]),
    ]
)
