#!/bin/bash
# hubkit_linux.sh [swift test arguments]: HubKit's tests on Linux, without a Mac (about a minute).
# Needs Swift 6.2 (SWIFT_BIN=/path/to/usr/bin if it isn't on the PATH). What needs Apple's
# networking or CryptoKit is left out, with its tests; .github/workflows/hubkit-test.yml has it all.
#   tools/check/hubkit_linux.sh --filter Companion
here=$(cd "$(dirname "$0")" && pwd); H=$here/../../FlashMoE-iOS/HubKit; H=$(cd "$H" && pwd)
W=${HUBKIT_WORK:-${TMPDIR:-/tmp}/hubkit-linux}; mkdir -p "$W/Sources/HubKit" "$W/Tests/HubKitTests"
[ -n "$SWIFT_BIN" ] && PATH=$SWIFT_BIN:$PATH
find "$W/Sources" "$W/Tests" -type l -delete
apple='URLRequest|URLSession|import CryptoKit|Insecure\.SHA1|import NaturalLanguage'
for f in "$H"/Sources/HubKit/*.swift; do grep -qE "$apple" "$f" || ln -s "$f" "$W/Sources/HubKit/"; done
ln -s "$here/linux/LinuxShim.swift" "$W/Sources/HubKit/"
skip=" $(tr '\n' ' ' < "$here/linux/skip.txt") "
for f in "$H"/Tests/HubKitTests/*.swift; do n=$(basename "$f" .swift); [[ $skip == *" $n "* ]] || ln -s "$f" "$W/Tests/HubKitTests/"; done
cat > "$W/Package.swift" <<'P'
// swift-tools-version: 6.0
import PackageDescription
let package = Package(name: "HubKit", targets: [
    .target(name: "HubKit", swiftSettings: [.swiftLanguageMode(.v5)]),
    .testTarget(name: "HubKitTests", dependencies: ["HubKit"], swiftSettings: [.swiftLanguageMode(.v5)]),
])
P
cd "$W" || exit 1
swift test "$@" > out.txt 2>&1; r=$?
grep -E "error:|: Test skipped|Fatal|crashed" out.txt | head -${LINES_MAX:-60}
awk '/Executed [0-9]+ tests?, with/ {last=$0} END {print last}' out.txt | sed 's/^[ \t]*//'
exit $r
