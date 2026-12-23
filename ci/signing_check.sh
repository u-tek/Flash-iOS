#!/bin/bash
# Finds out what Apple's signing accepts, in a couple of minutes instead of a full build:
# a tiny stand-in for the app and its widgets, with the same ids, signed for TestFlight with
# different sets of entitlements. Nothing is uploaded.
# Needs BUNDLE_ID, TEAM_ID, KEY_PATH, ASC_KEY_ID, ASC_ISSUER_ID and xcodegen.
# The logs are public: only results, request paths and error texts are printed.
set -uo pipefail
root=$(cd "$(dirname "$0")/.." && pwd)
w="${RUNNER_TEMP:-/tmp}/signing"; rm -rf "$w"; mkdir -p "$w/App" "$w/Widget"; cd "$w"
cat > App/App.swift <<'S'
import SwiftUI
@main struct Stub: App { var body: some Scene { WindowGroup { Text("Stub") } } }
S
cat > Widget/Widget.swift <<'S'
import WidgetKit
import SwiftUI
struct E: TimelineEntry { let date: Date }
struct P: TimelineProvider {
    func placeholder(in c: Context) -> E { E(date: .now) }
    func getSnapshot(in c: Context, completion: @escaping (E) -> Void) { completion(E(date: .now)) }
    func getTimeline(in c: Context, completion: @escaping (Timeline<E>) -> Void) { completion(Timeline(entries: [E(date: .now)], policy: .never)) }
}
@main struct W: Widget { var body: some WidgetConfiguration { StaticConfiguration(kind: "s", provider: P()) { _ in Text("Stub") } } }
S
cat > project.yml <<Y
name: Stub
options: { deploymentTarget: { iOS: "26.0" } }
settings: { base: { SWIFT_VERSION: "5.0", MARKETING_VERSION: "0.0.1", CURRENT_PROJECT_VERSION: "1", CODE_SIGNING_ALLOWED: NO, DEVELOPMENT_TEAM: "$TEAM_ID" } }
targets:
  FlashMoE:
    type: application
    platform: iOS
    sources: [App]
    settings: { base: { PRODUCT_BUNDLE_IDENTIFIER: "$BUNDLE_ID", GENERATE_INFOPLIST_FILE: YES, INFOPLIST_KEY_UILaunchScreen_Generation: YES } }
    dependencies: [{ target: FlashMoEStatus }]
  FlashMoEStatus:
    type: app-extension
    platform: iOS
    sources: [Widget]
    info: { path: Widget/Info.plist, properties: { CFBundleShortVersionString: "0.0.1", CFBundleVersion: "1", NSExtension: { NSExtensionPointIdentifier: com.apple.widgetkit-extension } } }
    settings: { base: { PRODUCT_BUNDLE_IDENTIFIER: "$BUNDLE_ID.status" } }
Y
xcodegen generate -q && xcodebuild archive -project Stub.xcodeproj -scheme FlashMoE -configuration Release \
  -destination 'generic/platform=iOS' -archivePath base.xcarchive > archive.log 2>&1 \
  || { grep -E "error:" archive.log | sort -u | head -20; tail -5 archive.log; exit 1; }
echo "CHECK stand-in built"

cat > options.plist <<'P'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>method</key><string>app-store-connect</string><key>signingStyle</key><string>automatic</string>
<key>destination</key><string>export</string><key>testFlightInternalTestingOnly</key><true/>
</dict></plist>
P
plutil -insert teamID -string "$TEAM_ID" options.plist

G=com.apple.security.application-groups; V=com.apple.developer.kernel.extended-virtual-addressing
# try <name> <keys the app goes without> <keys the widgets go without>
try() {
  local n=$1 a="$w/$1.xcarchive" t0=$SECONDS
  cp -R base.xcarchive "$a"
  cp "$root/FlashMoE-iOS/Config/FlashMoE.entitlements" "$n-app.plist"; cp "$root/FlashMoE-iOS/Config/FlashMoEStatus.entitlements" "$n-widget.plist"
  for k in $2; do /usr/libexec/PlistBuddy -c "Delete :$k" "$n-app.plist"; done
  for k in $3; do /usr/libexec/PlistBuddy -c "Delete :$k" "$n-widget.plist"; done
  local app="$a/Products/Applications/FlashMoE.app"
  codesign --force --sign - --entitlements "$n-widget.plist" --generate-entitlement-der "$app/PlugIns/FlashMoEStatus.appex" 2>/dev/null
  codesign --force --sign - --entitlements "$n-app.plist" --generate-entitlement-der "$app" 2>/dev/null
  xcodebuild -exportArchive -archivePath "$a" -exportPath "$w/$n" -exportOptionsPlist options.plist -allowProvisioningUpdates \
    -authenticationKeyPath "$KEY_PATH" -authenticationKeyID "$ASC_KEY_ID" -authenticationKeyIssuerID "$ASC_ISSUER_ID" > "$n.log" 2>&1
  local rc=$?
  if [ $rc -eq 0 ]; then
    echo "CHECK $n: signed ($((SECONDS - t0)) s)"
    rm -rf x; mkdir x; unzip -q "$w/$n"/*.ipa -d x
    for p in x/Payload/FlashMoE.app x/Payload/FlashMoE.app/PlugIns/FlashMoEStatus.appex; do
      security cms -D -i "$p/embedded.mobileprovision" > profile.plist 2>/dev/null
      codesign -d --entitlements - --xml "$p" > signed.plist 2>/dev/null
      echo "  $(basename "$p") is signed with: $(grep -o '<key>[^<]*' signed.plist | sed 's/<key>//; s/.*\.//' | tr '\n' ' '), keychain groups: $(plutil -extract keychain-access-groups json -o - signed.plist 2>/dev/null | sed "s/$TEAM_ID/TEAM/g")"
      echo "  $(basename "$p") profile allows: $(/usr/libexec/PlistBuddy -x -c 'Print :Entitlements' profile.plist | grep -o '<key>[^<]*' | sed 's/<key>//; s/.*\.//' | tr '\n' ' ')"
    done
  else
    echo "CHECK $n: REFUSED ($((SECONDS - t0)) s)"
    python3 "$root/ci/export_errors.py" "$n.log"
  fi
  return 0
}
if [ "${1:-}" = all ]; then
  # 23 Dec 2026: Apple refuses the first and third (an API key can't put an App Group on the
  # widgets' id) and signs the other two
  try as-it-is "" ""
  try widgets-without-the-group "" "$G"
  try app-without-extended-addressing "$V" ""
  try app-without-extended-addressing-widgets-without-the-group "$V" "$G"
fi
# what ios-release.yml does
(cd "$root" && bash ci/keychain_sharing.sh entitlements)
try shared-through-the-keychain "" ""
