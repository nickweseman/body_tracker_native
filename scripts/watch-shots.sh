#!/bin/bash
# macOS CI only: the Watch app with invented data on the smallest Watch. Usage: watch-shots.sh <watch app>
set -uo pipefail
run() { node scripts/run.mjs "$@"; }
mkdir -p build/shots
id=$(run 60 xcrun simctl list devices available | grep -m1 -F 'SE 3 (40mm)' | grep -oE '[0-9A-F-]{36}')
[ -n "$id" ] || { echo "No 40 mm Watch simulator"; exit 1; }
run 240 xcrun simctl bootstatus "$id" -b || exit 1
run 90 xcrun simctl install "$id" "$1" || exit 1
for demo in main stale empty complications; do
  SIMCTL_CHILD_BT_DEMO=$demo run 60 xcrun simctl launch --terminate-running-process "$id" com.nickweseman.bodytracker.watchkitapp || exit 1
  sleep 6 # drawing has no event to wait for
  run 30 xcrun simctl io "$id" screenshot "build/shots/watch-$demo.png" || exit 1
done
run 60 xcrun simctl shutdown "$id"
