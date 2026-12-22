#!/bin/bash
# Opens each scene of the app's screenshot mode on one simulator and saves a picture of it.
#   shots.sh <phone|wide|pad> <light|dark> <suffix> <FlashMoE.app> <scene>...
# -> shots/ui-<scene><suffix>.png. Fails if a scene couldn't be captured or the app quit.
set -uo pipefail
role=$1; mode=$2; suffix=$3; app=$4; shift 4
here=$(cd "$(dirname "$0")" && pwd)
bundle=io.github.utek.flashmoe
tmp=${RUNNER_TEMP:-/tmp}
lim() { perl -e 'alarm shift; exec @ARGV' "$@"; }   # each simctl call gets a time limit

x=$(ls -d /Applications/Xcode_27*.app 2>/dev/null | grep -viE 'beta|release_candidate|_rc' | sort -V | tail -1)
if [ -n "$x" ]; then sudo xcode-select -s "$x"; fi
if ! xcrun simctl list runtimes | grep -q iOS; then xcodebuild -downloadPlatform iOS; fi
xcrun simctl list -j runtimes devicetypes > "$tmp/sims.json"
read -r runtime devtype < <(python3 "$here/pick_sim.py" "$role" < "$tmp/sims.json")
if [ -z "${devtype:-}" ]; then
  python3 "$here/pick_sim.py" list < "$tmp/sims.json"
  echo "::error::no $role simulator"; exit 1
fi
echo "$role: $runtime $devtype"
udid=$(xcrun simctl create shots "$devtype" "$runtime")
xcrun simctl boot "$udid"
lim 400 xcrun simctl bootstatus "$udid" -b
xcrun simctl status_bar "$udid" override --time 9:41 --batteryState charged --batteryLevel 100 --cellularBars 4 --wifiBars 3 || true
xcrun simctl ui "$udid" appearance "$mode"
lim 120 xcrun simctl install "$udid" "$app" || { echo "::error::install failed"; exit 1; }
mkdir -p shots
bad=0
for scene in "$@"; do
  lim 60 xcrun simctl launch --terminate-running-process "$udid" "$bundle" -uiDemo "$scene" > /dev/null || echo "::warning::launch $scene failed"
  sleep 8
  out="shots/ui-$scene$suffix.png"
  if [ "$role" = wide ]; then
    # the Duo's screen that's on: its cover (it can't be unfolded from the command line)
    lim 30 xcrun simctl io "$udid" screenshot --display=1 "$out" > /dev/null 2>&1 || lim 30 xcrun simctl io "$udid" screenshot "$out" > /dev/null 2>&1
  else
    lim 30 xcrun simctl io "$udid" screenshot "$out" > /dev/null 2>&1
  fi
  if [ -s "$out" ]; then echo "captured $scene"; else echo "::error::no picture of $scene"; bad=1; fi
  c=$(xcrun simctl get_app_container "$udid" "$bundle" data 2>/dev/null || true)
  if [ -f "$c/Documents/uidemo-notes.txt" ]; then sed 's/^/    note: /' "$c/Documents/uidemo-notes.txt" | tail -8; rm -f "$c/Documents/uidemo-notes.txt"; fi
  if ! xcrun simctl spawn "$udid" launchctl list 2>/dev/null | grep -q "$bundle"; then
    echo "::error::The app quit in the $scene scene"; bad=1
    grep -h -A40 -E "=== CRASH|uncaught exception" "$c/Library/Application Support/Diagnostics/"*.log 2>/dev/null | head -60
  fi
done
xcrun simctl shutdown "$udid" || true
exit $bad
