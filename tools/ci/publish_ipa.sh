#!/bin/bash
# Usage: publish_ipa.sh <folder with FlashMoE.ipa> <build number>   (needs GH_TOKEN)
# Publishes the IPA as the latest release; the newest 3 are kept.
set -euo pipefail
new=$(cat "$(dirname "$0")/../../ci/whats_new.txt" 2>/dev/null || true)
cd "$1"; n=$2; r=$GITHUB_REPOSITORY; link="https://github.com/$r/releases/latest/download/FlashMoE.ipa"
# the dSYMs turn a crash report's offsets into function names
gh release create "build-$n" FlashMoE.ipa $(ls FlashMoE-dSYMs.zip 2>/dev/null) --repo "$r" --target "$GITHUB_SHA" --latest \
  --title "Build $n (${GITHUB_SHA::7})" \
  --notes "Unsigned-for-sideloading build of ${GITHUB_SHA::7}. Install with Sideloadly or AltStore (they sign it with your Apple ID). Permanent link to the newest build: $link

$new"
# listed newest first; the two workflows that publish count separately
gh release list --repo "$r" --limit 100 --json tagName -q '.[].tagName' \
  | grep '^build-' | tail -n +4 \
  | xargs -r -I{} gh release delete {} --repo "$r" --cleanup-tag -y
echo "### IPA: $link" >> "$GITHUB_STEP_SUMMARY"
