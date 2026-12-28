#!/bin/bash
# hubkit_linux.sh [swift test arguments]: HubKit's tests on Linux, without a Mac (about a minute).
# Needs Swift 6.2 (SWIFT_BIN=/path/to/usr/bin if it isn't on the PATH). The files that talk to the
# network are built with Linux's own URLSession; what needs CryptoKit or Apple's eye for names is left out (linux/skip.txt);
# .github/workflows/hubkit-test.yml has it all.
#   tools/check/hubkit_linux.sh --filter Companion
here=$(cd "$(dirname "$0")" && pwd); H=$here/../../FlashMoE-iOS/HubKit; H=$(cd "$H" && pwd)
W=${HUBKIT_WORK:-${TMPDIR:-/tmp}/hubkit-linux}; mkdir -p "$W/Sources/HubKit" "$W/Tests/HubKitTests"
[ -n "$SWIFT_BIN" ] && PATH=$SWIFT_BIN:$PATH
find "$W/Sources" "$W/Tests" -type l -delete
# linux FILE FOLDER: the file as it is, or a copy that finds URLSession where Linux has it
linux() {
  if grep -qE 'URLRequest|URLSession|HTTPURLResponse' "$1"; then
    sed -E '0,/^import (Foundation|XCTest)$/s//&; import FoundationNetworking/' "$1" > "$W/new"
    cmp -s "$W/new" "$2/$(basename "$1")" || cp "$W/new" "$2/$(basename "$1")"
  else rm -f "$2/$(basename "$1")"; ln -s "$1" "$2/"; fi
}
apple='import CryptoKit|Insecure\.SHA1'
for f in "$H"/Sources/HubKit/*.swift; do grep -qE "$apple" "$f" || linux "$f" "$W/Sources/HubKit"; done
ln -s "$here"/linux/Linux*.swift "$W/Sources/HubKit/"
skip=" $(grep -v / "$here/linux/skip.txt" | tr '\n' ' ') "   # whole files; a line with a slash is one test
for f in "$H"/Tests/HubKitTests/*.swift; do n=$(basename "$f" .swift); [[ $skip == *" $n "* ]] || linux "$f" "$W/Tests/HubKitTests"; done
cat > "$W/Package.swift" <<'P'
// swift-tools-version: 6.0
import PackageDescription
let package = Package(name: "HubKit", targets: [
    .target(name: "HubKit", swiftSettings: [.swiftLanguageMode(.v5)]),
    .testTarget(name: "HubKitTests", dependencies: ["HubKit"], swiftSettings: [.swiftLanguageMode(.v5)]),
])
P
cd "$W" || exit 1
swift test $(sed -n 's|^\(.*/.*\)$|--skip \1$|p' "$here/linux/skip.txt") "$@" > out.txt 2>&1; r=$?
grep -E "error:|: Test skipped|Fatal|crashed" out.txt | head -${LINES_MAX:-60}
awk '/Executed [0-9]+ tests?, with/ {last=$0} END {print last}' out.txt | sed 's/^[ \t]*//'
exit $r
