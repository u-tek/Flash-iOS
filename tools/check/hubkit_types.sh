#!/bin/bash
# hubkit_types.sh: type-checks every HubKit file on Linux, the networked ones too (about 20 s).
# Needs Swift 6.2 (SWIFT_BIN=/path/to/usr/bin if it isn't on the PATH). No output means it's fine,
# but for one line that is always there: 'URLSession' has no member 'bytes' (Apple's only).
here=$(cd "$(dirname "$0")" && pwd); W=$(mktemp -d); trap 'rm -rf "$W"' EXIT; mkdir "$W/src" "$W/mod"
[ -n "$SWIFT_BIN" ] && PATH=$SWIFT_BIN:$PATH
for f in "$here"/../../FlashMoE-iOS/HubKit/Sources/HubKit/*.swift; do
  sed -E 's/^import Foundation$/import Foundation; import FoundationNetworking/; s/^import (CryptoKit|NaturalLanguage)$/import StubKit/' "$f" > "$W/src/$(basename "$f")"
done
cd "$W" || exit 1
swiftc -emit-module -module-name StubKit -o mod/StubKit.swiftmodule "$here/linux/StubKit.swift" || exit 1
swiftc -typecheck -wmo -swift-version 5 -module-name HubKit -I mod src/*.swift "$here/linux/LinuxShim.swift" 2>&1 \
  | grep -E "^src.*error:" | grep -vE "Archive.swift.*(Insecure|decompressed|zlib)" | sort -u
