#!/bin/bash
# Screenshots only: llama.cpp's release framework has no iOS Simulator build, so
# the simulator gets a stand-in that exports the same symbols as empty functions.
# The app links and runs; nothing in screenshot mode calls a model. Never shipped.
# Usage: tools/ci/llama_sim_stub.sh FlashMoE-iOS/LocalEngines
set -euo pipefail
PKG="$1"
URL=$(grep -o 'https://github.com/ggml-org/llama.cpp/releases/download/[^"]*xcframework.zip' "$PKG/Package.swift")
W="${RUNNER_TEMP:-/tmp}/llama-sim"
rm -rf "$W" && mkdir -p "$W" && cd "$W"
curl -sfL -o x.zip "$URL"
unzip -q x.zip
DEV=$(find . -type d -path '*ios-arm64/llama.framework' | head -1)
[ -n "$DEV" ] || { echo "no iOS slice"; exit 1; }
xcrun nm -gU "$DEV/llama" | awk 'NF==3 {
  n++
  if ($2=="T") printf "void f%d(void) __asm__(\"%s\");\nvoid f%d(void) {}\n", n, $3, n
  else printf "char d%d[64] __asm__(\"%s\");\n", n, $3
}' > stub.c
echo "stub symbols: $(grep -c __asm__ stub.c)"
SIM=sim/llama.framework
mkdir -p "$SIM"
cp -R "$DEV/Headers" "$DEV/Modules" "$DEV/Info.plist" "$SIM/"
plutil -replace CFBundleSupportedPlatforms -json '["iPhoneSimulator"]' "$SIM/Info.plist"
xcrun -sdk iphonesimulator clang -target arm64-apple-ios17.0-simulator -dynamiclib -w \
  -install_name @rpath/llama.framework/llama -o "$SIM/llama" stub.c
xcodebuild -create-xcframework -framework "$PWD/$DEV" -framework "$PWD/$SIM" -output "$PWD/llama.xcframework"
cd "$OLDPWD"
rm -rf "$PKG/llama.xcframework"
cp -R "$W/llama.xcframework" "$PKG/llama.xcframework"
# point the package at the local copy
python3 - "$PKG/Package.swift" <<'PY'
import re, sys
p = sys.argv[1]
s = open(p).read()
s = re.sub(r'(name: "llama",\s*)url: "[^"]+",\s*checksum: "[^"]+"', r'\1path: "llama.xcframework"', s)
open(p, "w").write(s)
PY
grep -n 'name: "llama"' -A2 "$PKG/Package.swift"
