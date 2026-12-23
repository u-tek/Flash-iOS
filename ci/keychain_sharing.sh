#!/bin/bash
# The app and its widgets share through a keychain group in the builds CI signs.
#   keychain_sharing.sh entitlements      put the group in both entitlements, in place of the App Group
#   keychain_sharing.sh app <X.app>       write its name where Shared/WidgetStorage.swift looks
# Needs TEAM_ID and BUNDLE_ID. macOS only (PlistBuddy).
set -euo pipefail
cd "$(dirname "$0")/.."
pb=/usr/libexec/PlistBuddy
group="$TEAM_ID.$BUNDLE_ID.widgets"
case "$1" in
  entitlements)
    for f in FlashMoE-iOS/Config/*.entitlements; do
      $pb -c "Delete :com.apple.security.application-groups" "$f" || true
      $pb -c "Add :keychain-access-groups array" "$f"
      # the app's own group first: that's where its API keys are and stay
      [[ "$f" == *Status* ]] || $pb -c "Add :keychain-access-groups: string $TEAM_ID.$BUNDLE_ID" "$f"
      $pb -c "Add :keychain-access-groups: string $group" "$f"
    done ;;
  app)
    for p in "$2/Info.plist" "$2"/PlugIns/*.appex/Info.plist; do
      $pb -c "Delete :WidgetKeychainGroup" "$p" 2>/dev/null || true
      $pb -c "Add :WidgetKeychainGroup string $group" "$p"
    done ;;
esac
