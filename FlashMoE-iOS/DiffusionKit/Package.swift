// swift-tools-version:5.9
// Apple's ml-stable-diffusion Swift pipeline (MIT, see LICENSE.md), vendored at
// commit ea2805d without the Stable Diffusion 3 files: those need swift-transformers
// 0.1.8 exactly, which clashes with the 1.x the LLM engines use.
import PackageDescription

let package = Package(
    name: "DiffusionKit",
    platforms: [.iOS(.v17), .macOS(.v14)],
    products: [
        .library(name: "StableDiffusion", targets: ["StableDiffusion"]),
    ],
    targets: [
        .target(name: "StableDiffusion", path: "Sources/StableDiffusion"),
    ],
    swiftLanguageVersions: [.v5]
)
