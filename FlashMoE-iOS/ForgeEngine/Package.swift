// swift-tools-version: 6.2
// ForgeEngine — ANEMLL Forge's engine for Qwen4-35B-A3B on phones whose Neural Engine and
// GPU can share the work (iOS 27, A20 Pro): https://github.com/Anemll/anemll-forge, branch
// qwen4-35B, v0.2.6 (bfdb8d5). MIT, see LICENSE; the notices of what it took in are next to it.
//
// ForgeCore is its engine as it is, but for the few lines marked "expert use" and q4_expert_use.h.
// Forge is its Swift half, without its app and benchmarks; ForgeRunner.swift, Support.swift,
// Weights.swift and Package.swift are this app's.
import PackageDescription

let package = Package(
    name: "ForgeEngine",
    platforms: [.iOS(.v26), .macOS(.v26)],
    products: [.library(name: "Forge", targets: ["Forge"])],
    targets: [
        .target(
            name: "ForgeCore",
            // read in by qwen4_m6_hybrid_engine.mm, not built by themselves
            exclude: ["q4_ane_prefill.inc.mm", "q4_metal4_full.inc.mm", "q4_route_trace.inc.mm",
                      "test_verify_device.inc.mm", "v026_context_copy.inc.mm", "v026_layer39_trim.inc.mm"],
            cxxSettings: [.unsafeFlags(["-O3", "-fobjc-arc", "-w"])],
            linkerSettings: [.linkedFramework("Foundation"), .linkedFramework("Metal"),
                             .linkedFramework("MetalPerformanceShaders"), .linkedFramework("Accelerate"), .linkedLibrary("c++")]),
        .target(
            name: "Forge",
            dependencies: ["ForgeCore"],
            swiftSettings: [.swiftLanguageMode(.v5)]),
    ],
    cxxLanguageStandard: .gnucxx17
)
