#!/bin/bash
# Runs PickTests on each recommended model, downloading one at a time.
# $PICKS, one per line:  <repo>                      an MLX folder
#                        <repo> - sees               an MLX folder that reads photos
#                        <repo> <file> [<mmproj>]    a GGUF file, and its vision file
#                        <repo> <file> +<repo>/<file>  a GGUF file, and its helper from another repo
set -uo pipefail
M="$RUNNER_TEMP/pick"; bad=0
common=(-scheme LocalEngines -destination 'platform=macOS' -skipMacroValidation -skipPackagePluginValidation -derivedDataPath "$RUNNER_TEMP/dd")
xcodebuild build-for-testing "${common[@]}" > "$RUNNER_TEMP/build.log" 2>&1 || { grep -E "error:" "$RUNNER_TEMP/build.log" | sort -u | head -30; exit 1; }
. "$(dirname "$0")/fetch.sh"
get() { fetch "https://huggingface.co/$1/resolve/main/$2" "$M/$2"; }
while read -r repo file extra; do
  [ -n "$repo" ] || continue
  rm -rf "$M"; mkdir -p "$M"
  mmproj=; sees=; helper=
  if [ -z "$file" ] || [ "$file" = - ]; then
    path=$M; [ "$extra" = sees ] && sees=1
    for f in $(curl -sfL "https://huggingface.co/api/models/$repo/tree/main" | python3 -c 'import json,sys; [print(x["path"]) for x in json.load(sys.stdin) if x["type"]=="file" and not x["path"].startswith(".")]'); do get "$repo" "$f" || bad=1; done
  else
    path=$M/$file; get "$repo" "$file" || bad=1
    if [ "${extra#+}" != "$extra" ]; then
      h=${extra#+}; helper=$M/${h##*/}; get "${h%/*}" "${h##*/}" || bad=1
    elif [ -n "$extra" ]; then mmproj=$M/$extra; sees=1; get "$repo" "$extra" || bad=1; fi
  fi
  echo "CHECK == $repo ${file#-} ($(du -sh "$M" | cut -f1 | tr -d ' '))"
  TEST_RUNNER_LOCAL_PICK=$path TEST_RUNNER_LOCAL_PICK_MMPROJ=$mmproj TEST_RUNNER_LOCAL_PICK_SEES=$sees TEST_RUNNER_LOCAL_PICK_HELPER=$helper \
    xcodebuild test-without-building "${common[@]}" -only-testing:LocalEnginesTests/PickTests -only-testing:LocalEnginesTests/ChatTemplateTests 2>&1 \
    | grep -E "CHECK |error:|Test Case|Executed|\*\* TEST" | grep -v "^\s*$" | tail -30
  [ "${PIPESTATUS[0]}" = 0 ] || { echo "::error::$repo didn't pass"; bad=1; }
done <<< "$PICKS"
exit $bad
