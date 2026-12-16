// swift-tools-version: 6.0
// HubKit: the app's provider-independent logic (messages, cloud API wire formats,
// SSE streaming, markdown parsing, the agent tool loop). No UI, so it is unit
// tested with `swift test` on CI (.github/workflows/hubkit-test.yml).
import PackageDescription

let package = Package(
    name: "HubKit",
    platforms: [.iOS(.v18), .macOS(.v15)],
    products: [.library(name: "HubKit", targets: ["HubKit"])],
    targets: [
        .target(name: "HubKit", swiftSettings: [.swiftLanguageMode(.v5)]),
        .testTarget(name: "HubKitTests", dependencies: ["HubKit"], swiftSettings: [.swiftLanguageMode(.v5)]),
    ]
)
