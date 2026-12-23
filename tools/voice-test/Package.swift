// swift-tools-version: 6.0
// The voice of voice mode, for real, on a Mac (.github/workflows/voice-test.yml).
import PackageDescription

let package = Package(
    name: "VoiceTest",
    platforms: [.macOS(.v15)],
    dependencies: [
        .package(url: "https://github.com/FluidInference/FluidAudio", exact: "0.18.7"),   // as in project.yml
        .package(path: "../../FlashMoE-iOS/HubKit"),
    ],
    targets: [
        .testTarget(name: "VoiceTests", dependencies: ["FluidAudio", "HubKit"], swiftSettings: [.swiftLanguageMode(.v5)]),
    ]
)
