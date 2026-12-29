#!/bin/bash
# check.sh zh-strokes.bin: draws every stroke of every character as it should be, shaken, moved, backwards and out of turn, and
# says what HubKit's Stroke*.swift make of it. Needs Swift (SWIFT_BIN=/path/to/usr/bin if it isn't on the PATH).
set -e
here=$(cd "$(dirname "$0")" && pwd); H=$(cd "$here/../../../FlashMoE-iOS/HubKit/Sources/HubKit" && pwd); W=${TMPDIR:-/tmp}/strokes; mkdir -p "$W/Sources/measure"
[ -n "$SWIFT_BIN" ] && PATH=$SWIFT_BIN:$PATH
printf '// swift-tools-version: 6.0\nimport PackageDescription\nlet package = Package(name: "measure", targets: [.executableTarget(name: "measure", swiftSettings: [.swiftLanguageMode(.v5)])])\n' > "$W/Package.swift"
for f in Shapes Check; do ln -sf "$H/Stroke$f.swift" "$W/Sources/measure/"; done
ln -sf "$here/measure.swift" "$W/Sources/measure/main.swift"
file=$(realpath "$1"); cd "$W"; ${SLOT:-} swift build -c release 2>&1 | grep -E 'error|warning: var' || true
.build/release/measure "$file"
