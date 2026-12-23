#!/bin/bash
# Usage: package_ipa.sh <FlashMoE.xcarchive> <out folder>
# Makes FlashMoE.ipa for sideloading (iloader, Sideloadly, AltStore) and FlashMoE-dSYMs.zip.
# The TestFlight app has the team in its bundle id (BUNDLE_ID); the public file gets the plain one
# (BASE_ID), and nothing is written if the team (TEAM_ID) is still in there anywhere.
set -euo pipefail
archive=$1; out=$2; w=$(mktemp -d)
mkdir -p "$w/Payload" "$out"
cp -R "$archive/Products/Applications/FlashMoE.app" "$w/Payload/"
cp -R "$archive/dSYMs" "$w/" 2>/dev/null || mkdir -p "$w/dSYMs"
app="$w/Payload/FlashMoE.app"
if [[ -n "${BUNDLE_ID:-}" && "$BUNDLE_ID" != "$BASE_ID" ]]; then
  find "$app" "$w/dSYMs" -name Info.plist 2>/dev/null | while IFS= read -r p; do
    plutil -convert xml1 "$p"; BID="$BUNDLE_ID" NEW="$BASE_ID" perl -pi -e 's/\Q$ENV{BID}\E/$ENV{NEW}/g' "$p"
    [[ "$p" == *.dSYM/* ]] || plutil -convert binary1 "$p"
  done
  if [[ -n "${TEAM_ID:-}" ]] && grep -rlF "$TEAM_ID" "$w" | sed "s|$w/||" | grep .; then
    echo "::error::the team id is still in the files above"; exit 1
  fi
fi
# nested code first, then the app with our entitlements, so a re-signer can see them
find "$app" -depth -mindepth 1 \( -name "*.framework" -o -name "*.dylib" -o -name "*.appex" \) -print0 \
  | xargs -0 -I{} codesign --force --sign - {} || true
for e in FlashMoEStatus FlashMoE; do git show "HEAD:FlashMoE-iOS/Config/$e.entitlements" > "$w/$e.entitlements"; done
codesign --force --sign - --entitlements "$w/FlashMoEStatus.entitlements" --generate-entitlement-der "$app/PlugIns/FlashMoEStatus.appex"
codesign --force --sign - --entitlements "$w/FlashMoE.entitlements" --generate-entitlement-der "$app"
codesign -d --entitlements :- "$app" 2>/dev/null | plutil -p - || true
echo "CHECK ipa: $(plutil -extract CFBundleIdentifier raw "$app/Info.plist") $(plutil -extract CFBundleVersion raw "$app/Info.plist"), extensions: $(ls "$app/PlugIns" | tr '\n' ' ')"
out=$(cd "$out" && pwd); rm -f "$out/FlashMoE.ipa" "$out/FlashMoE-dSYMs.zip"
(cd "$w" && zip -qry "$out/FlashMoE.ipa" Payload && zip -qry "$out/FlashMoE-dSYMs.zip" dSYMs)
rm -rf "$w"; ls -lh "$out/FlashMoE.ipa"
