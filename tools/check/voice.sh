#!/bin/bash
# voice.sh <mlx-swift 0.33.1 checkout> <model folder> [golden folder]: builds VoiceEngine on Linux and
# compares it with the original (tools/voice/golden.py writes the golden folder). The first build
# takes half an hour, as all of MLX is compiled, then a minute; the tests take ten. Needs Swift 6.2 or
# later (SWIFT_BIN), libopenblas-dev and liblapack-dev, and VOICE_WORK for the build. In the checkout,
# Package.swift leaves two things out on Linux without a graphics card that are needed here: take the lines
# with "mlx-c/mlx/c/fast.cpp", "MLXFast.swift" and "MLXFastKernel.swift" out of that part.
here=$(cd "$(dirname "$0")" && pwd); V="$here/../../FlashMoE-iOS/VoiceEngine"; W=${VOICE_WORK:-/tmp/voice-linux}
[ $# -ge 2 ] || { sed -n 2,9p "$0"; exit 1; }
mkdir -p "$W/Sources" "$W/Tests" && cd "$W" || exit 1
ln -sfn "$(realpath "$V")/Sources/VoiceEngine" Sources/VoiceEngine; ln -sfn "$(realpath "$V")/Tests/VoiceEngineTests" Tests/VoiceEngineTests
cat > Package.swift <<P
// swift-tools-version: 6.2
import PackageDescription
let package = Package(name: "voice", platforms: [.macOS(.v14)], dependencies: [.package(path: "$(realpath "$1")")], targets: [
    .target(name: "VoiceEngine", dependencies: [.product(name: "MLX", package: "mlx-swift"), .product(name: "MLXRandom", package: "mlx-swift")], swiftSettings: [.swiftLanguageMode(.v5)]),
    .testTarget(name: "VoiceEngineTests", dependencies: ["VoiceEngine"], swiftSettings: [.swiftLanguageMode(.v5)])])
P
export SPM_CUDA=0 VOICE_MODEL=$(realpath "$2") VOICE_GOLDEN=${3:+$(realpath "$3")}
"${SWIFT_BIN:+$SWIFT_BIN/}swift" test -c release -Xswiftc -enable-testing
