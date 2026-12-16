// swift-tools-version: 6.0
// ZimKit: reads Kiwix/openZIM .zim files (offline Wikipedia and friends) without libzim:
// header, path and title indexes, clusters (uncompressed or zstd), redirects, metadata.
// Tested with `swift test` on CI against openzim/zim-testing-suite (.github/workflows/zimkit-test.yml).
import PackageDescription

let package = Package(
    name: "ZimKit",
    platforms: [.iOS(.v17), .macOS(.v14)],
    products: [.library(name: "ZimKit", targets: ["ZimKit"])],
    dependencies: [
        .package(url: "https://github.com/facebook/zstd", exact: "1.5.7"),
    ],
    targets: [
        .target(name: "ZimKit", dependencies: [.product(name: "libzstd", package: "zstd")],
                swiftSettings: [.swiftLanguageMode(.v5)]),
        .testTarget(name: "ZimKitTests", dependencies: ["ZimKit"], swiftSettings: [.swiftLanguageMode(.v5)]),
    ]
)
