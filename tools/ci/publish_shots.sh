#!/bin/bash
# Puts shots/*.png on the "ui-shots" pre-release (or the one named in SHOTS_TAG, so branches that
# are worked on at the same time don't replace each other's): publish_shots.sh <name of this set>
set -eu
ls shots/*.png > /dev/null 2>&1 || { echo "no pictures"; exit 0; }
repo=$GITHUB_REPOSITORY
tag=${SHOTS_TAG:-ui-shots}
gh release view "$tag" --repo "$repo" > /dev/null 2>&1 || \
  gh release create "$tag" --repo "$repo" --prerelease --title "UI screenshots${SHOTS_TAG:+ ($SHOTS_TAG)}" \
    --notes "Simulator screenshots from the UI screenshots workflow (replaced on each run)." || true
echo "commit ${GITHUB_SHA::7}" > "shots/commit-$1.txt"
gh release upload "$tag" shots/*.png "shots/commit-$1.txt" --repo "$repo" --clobber
