#!/bin/bash
# Puts shots/*.png on the "ui-shots" pre-release: publish_shots.sh <name of this set>
set -eu
ls shots/*.png > /dev/null 2>&1 || { echo "no pictures"; exit 0; }
repo=$GITHUB_REPOSITORY
gh release view ui-shots --repo "$repo" > /dev/null 2>&1 || \
  gh release create ui-shots --repo "$repo" --prerelease --title "UI screenshots" \
    --notes "Simulator screenshots from the UI screenshots workflow (replaced on each run)." || true
echo "commit ${GITHUB_SHA::7}" > "shots/commit-$1.txt"
gh release upload ui-shots shots/*.png "shots/commit-$1.txt" --repo "$repo" --clobber
