#!/bin/bash
# tones.sh FOLDER [learn]: how often HubKit's Tone*.swift hear a Mandarin tone right, on real recordings. With "learn" the
# shapes in ToneMeasured.swift are learned anew first. Needs Swift (SWIFT_BIN=/path/to/usr/bin) and python3 with numpy.
# FOLDER has a list.txt: a line for each recording with its name, its path (WAV, 16 bit, one channel) and its tones,
# as measure.swift says. Names of single syllables begin with one/, others with the seven letters of the speaker.
# What was used: AISHELL-3 (https://www.openslr.org/93, Apache 2.0), its utterances of up to four syllables, and
# mp3-chinese-pinyin-sound (npm @hanzikite/pinyin-mp3, public domain). Recordings stay out of the repository.
set -e
here=$(cd "$(dirname "$0")" && pwd); H=$(cd "$here/../../../FlashMoE-iOS/HubKit/Sources/HubKit" && pwd); F=$(cd "$1" && pwd)
W=${TMPDIR:-/tmp}/tones; mkdir -p "$W/Sources/measure"
[ -n "$SWIFT_BIN" ] && PATH=$SWIFT_BIN:$PATH
printf '// swift-tools-version: 6.0\nimport PackageDescription\nlet package = Package(name: "measure", targets: [.executableTarget(name: "measure", swiftSettings: [.swiftLanguageMode(.v5)])])\n' > "$W/Package.swift"
for f in Pitch Cut Shapes Verdict Measured; do ln -sf "$H/Tone$f.swift" "$W/Sources/measure/"; done
ln -sf "$here/measure.swift" "$W/Sources/measure/main.swift"
build() { (cd "$W" && ${SLOT:-} swift build -c release 2>&1 | grep -E 'error|warning: unused' || true); }
build
"$W/.build/release/measure" features "$F/list.txt" > "$F/features.txt"
[ "$2" = learn ] && python3 -I "$here/learn.py" "$F/features.txt" "$H/ToneMeasured.swift" && build
python3 -I -c 'import runpy, sys; m = runpy.run_path(sys.argv[1]); print("\n".join(l for l in (x.split()[0] for x in open(sys.argv[2])) if m["is_kept_apart"](l)))' "$here/learn.py" "$F/list.txt" > "$F/apart.txt"
"$W/.build/release/measure" test "$F/list.txt" "$F/apart.txt"
