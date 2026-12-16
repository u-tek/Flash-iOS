// swift-tools-version:5.10
// CI-only harness: compiles the app's Hub/Tools/SSH.swift (copied in by the
// workflow) and runs it against a throwaway sshd on the macOS runner.
import PackageDescription

let package = Package(
    name: "SSHTest",
    platforms: [.macOS(.v15)],
    dependencies: [
        .package(path: "../../FlashMoE-iOS/HubKit"),
        .package(url: "https://github.com/apple/swift-nio-ssh", from: "0.9.1"),
        .package(url: "https://github.com/apple/swift-nio", from: "2.81.0"),
    ],
    targets: [
        .executableTarget(name: "SSHTest", dependencies: [
            "HubKit",
            .product(name: "NIOSSH", package: "swift-nio-ssh"),
            .product(name: "NIOCore", package: "swift-nio"),
            .product(name: "NIOPosix", package: "swift-nio"),
        ]),
    ],
    swiftLanguageVersions: [.v5]
)
