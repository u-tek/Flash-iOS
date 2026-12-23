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
  pid=
  for try in 1 2 3; do   # a busy simulator sometimes doesn't answer
    pid=$(lim 60 xcrun simctl launch --terminate-running-process "$udid" "$bundle" -uiDemo "$scene" | awk '{print $2}' || true)
    [ -n "$pid" ] && break
    echo "::warning::the simulator didn't launch $scene (try $try)"
  done
  if [ -z "$pid" ]; then echo "::error::no launch of $scene"; bad=1; continue; fi
  # the app says when it has opened the scene; then time for the transition and the light
  # (and for the scenes that open something a moment later)
  c=$(xcrun simctl get_app_container "$udid" "$bundle" data 2>/dev/null || true)
  notes="$c/Documents/uidemo-notes.txt"
  for _ in $(seq 1 40); do grep -qs "^open: $scene\$" "$notes" && break; sleep 0.5; done
  if [ "$scene" = queue ]; then   # it talks to tools/ci/fake_model.py, and says how that went
    for _ in $(seq 1 180); do grep -qs "^queue: done\$" "$notes" && break; sleep 0.5; done
    if ! grep -qs "^queue: done\$" "$notes" || grep -q "^queue: FAIL" "$notes"; then echo "::error::the queue check failed"; bad=1; fi
    grep "^queue:" "$notes" | sed 's/^/CHECK /'
  fi
  sleep 6
  out="shots/ui-$scene$suffix.png"
  for try in 1 2 3 4; do   # the simulator sometimes refuses a picture and takes the next one
    if [ "$role" = wide ]; then
      # the Duo's screen that's on: its cover (it can't be unfolded from the command line)
      lim 30 xcrun simctl io "$udid" screenshot --display=1 "$out" > /dev/null 2>&1 || lim 30 xcrun simctl io "$udid" screenshot "$out" > /dev/null 2>&1
    else
      lim 30 xcrun simctl io "$udid" screenshot "$out" > /dev/null 2>&1
    fi
    [ -s "$out" ] && break
    echo "::warning::no picture of $scene (try $try)"; sleep 5
  done
  # how busy the app is while nothing is happening (its process is one of the Mac's own)
  cpu=$(lim 20 top -l 2 -s 2 -pid "$pid" -stats cpu 2>/dev/null | tail -1 | tr -d ' ')
  if [ -s "$out" ]; then echo "captured $scene, cpu ${cpu:-?}%"; else echo "::error::no picture of $scene, cpu ${cpu:-?}%"; bad=1; fi
  if [ ! -s "$out" ] || [ "${cpu%%.*}" -gt 60 ] 2>/dev/null; then
    rm -f "$tmp/sample.txt"
    lim 60 sudo sample "$pid" 2 -mayDie -file "$tmp/sample.txt" 2>&1 | tail -3
    if [ -f "$tmp/sample.txt" ]; then sed -n '/^Call graph/,/^Total number/p' "$tmp/sample.txt" | head -90; fi
  fi
  if [ ! -s "$out" ]; then
    # is it the app or the simulator? What crashed on this Mac lately, and does a picture work now
    ps -o pid,stat,%cpu,etime,comm -p "$pid"
    find ~/Library/Logs/DiagnosticReports /Library/Logs/DiagnosticReports -name '*.ips' -mmin -5 2>/dev/null | while read -r f; do
      echo "crash report: $(basename "$f")"
      python3 "$here/crash_summary.py" "$f"
    done
    lim 60 xcrun simctl io "$udid" screenshot "$out" 2>&1 | tail -2
    [ -s "$out" ] && echo "a later try worked"
  fi
  if [ -f "$notes" ]; then sed 's/^/    note: /' "$notes" | tail -8; rm -f "$notes"; else echo "::warning::$scene never said it was open"; fi
  if ! ps -p "$pid" > /dev/null; then
    echo "::error::The app quit in the $scene scene"; bad=1
    grep -h -A40 -E "=== CRASH|uncaught exception" "$c/Library/Application Support/Diagnostics/"*.log 2>/dev/null | head -60
  fi
done
xcrun simctl shutdown "$udid" || true
exit $bad
