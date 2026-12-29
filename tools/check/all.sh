#!/bin/bash
# all.sh [last good commit]: finds, without a Mac, what a compile on one would only say ten
# minutes later. They read the code as text, so they also name things that are fine: compare with
# what they said before your change (the README's "Checking without a Mac" has the usual lines).
here=$(cd "$(dirname "$0")" && pwd); cd "$here/../../FlashMoE-iOS" || exit 1; O=$(mktemp -d); trap 'rm -rf "$O"' EXIT
base=${1:-HEAD}
mapfile -t mine < <( (git diff --relative --name-only --diff-filter=AM "$base" -- .; git ls-files --others --exclude-standard .) \
  | grep 'swift$' | grep -vE '^(HubKit|LocalEngines|ForgeEngine|ComfyKit|ComfyEngine|ZimKit|DiffusionKit|VoiceEngine|StatusWidget)/' | sort -u)
run() { python3 -I "$here/$1.py" "${@:2}" > "$O/$1.txt" 2>&1 & }
for c in enums dups observed once bindings assigned empties leaves widths; do run $c; done
[ ${#mine[@]} -gt 0 ] && { run members "${mine[@]}"; run names "${mine[@]}"; run scope "${mine[@]}"; }
[ -n "$1" ] && run removed "$1"
command -v "${SWIFT_BIN:+$SWIFT_BIN/}swiftc" > /dev/null && [ ${#mine[@]} -gt 0 ] && \
  for f in "${mine[@]}"; do "${SWIFT_BIN:+$SWIFT_BIN/}swiftc" -frontend -parse "$f" 2>&1 | grep error; done > "$O/syntax.txt"
wait
echo "${#mine[@]} app files changed since $base"
for f in "$O"/*.txt; do echo "== $(basename "$f" .txt)"; head -${LINES_MAX:-40} "$f" | cut -c1-200; done
