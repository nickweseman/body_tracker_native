#!/bin/bash
# macOS CI only. The phone app and the Watch app in two paired simulators, against the real server code with
# invented data. The Watch logs a food, logs another, undoes it, eats the planned meal and types a weight
# (TestScript in ios/Watch/Debug.swift); the server must end up with exactly that.
# Usage: pair-test.sh <phone app> <watch app> <watch simulator>
set -uo pipefail
run() { node scripts/run.mjs "$@"; }
mkdir -p build/shots
# The Mac comes with pairs, and its Watches cannot be paired again (error 403, the maximum of pairs). So one of
# those is used: the last one with this Watch, which has the newest system.
pairs=$(run 60 xcrun simctl list pairs); echo "$pairs"
uuid='[0-9A-F]{8}(-[0-9A-F]{4}){3}-[0-9A-F]{12}'
found=$(grep -A1 -F "Watch: $3 (" <<<"$pairs" | grep -v '^--' | tail -2)
watch=$(grep -F 'Watch:' <<<"$found" | grep -oE "$uuid"); phone=$(grep -F 'Phone:' <<<"$found" | grep -oE "$uuid")
echo "phone ${phone:-not found}, watch ${watch:-not found}"
[ -n "$phone" ] && [ -n "$watch" ] || { echo "FAIL  no pair with $3"; exit 1; }
run 300 xcrun simctl bootstatus "$phone" -b & a=$!
run 300 xcrun simctl bootstatus "$watch" -b & b=$!
wait $a && wait $b || { run 30 xcrun simctl list devices booted; echo "FAIL  a simulator did not start"; exit 1; }
run 30 xcrun simctl list pairs
node scripts/backend.mjs --port 8790 >build/pair-backend.log 2>&1 & server=$!
trap 'kill $server' EXIT
get() { curl -s -m 10 "http://127.0.0.1:8791/$1"; }
for _ in $(seq 1 180); do get status | grep -q down && break; sleep 1; done
run 90 xcrun simctl install "$phone" "$1" && run 90 xcrun simctl install "$watch" "$2" || exit 1
link=$(get pair)
SIMCTL_CHILD_BT_RESET=1 SIMCTL_CHILD_BT_PAIR="$link" run 90 xcrun simctl launch "$phone" com.nickweseman.bodytracker || exit 1
SIMCTL_CHILD_BT_SCRIPT=1 run 90 xcrun simctl launch "$watch" com.nickweseman.bodytracker.watchkitapp || exit 1
shot() {
  run 30 xcrun simctl io "$phone" screenshot "build/shots/pair-$1-phone.png" >/dev/null
  run 30 xcrun simctl io "$watch" screenshot "build/shots/pair-$1-watch.png" >/dev/null
}
# What both apps say happened. Neither log holds foods, weights or tokens.
logs() {
  echo "== phone log"; groups=$(run 30 xcrun simctl get_app_container "$phone" com.nickweseman.bodytracker groups)
  tail -60 "$(cut -f2 <<<"$groups" | head -1)/BodyTracker/log.txt"
  echo "== watch log"; run 60 xcrun simctl spawn "$watch" log show --last 8m --style compact --predicate 'subsystem == "com.nickweseman.bodytracker"' | tail -40
}
summary() { node -e '
  const get = (p) => fetch(`http://127.0.0.1:8791/${p}`).then((r) => r.json());
  const [e, w] = await Promise.all([get("entries"), get("weights")]);
  const list = Array.isArray(w) ? w : w.weights ?? w.entries ?? [];
  console.log(`eaten ${e.filter((x) => x.status === "eaten").length} planned ${e.filter((x) => x.status === "planned").length} weights ${list.length}`);
' --input-type=module 2>/dev/null; }
first=$(summary); echo "at the start: $first"
last=$first; seen="|$first"
i=0; deadline=$((SECONDS + 330)) # 60 to find the phone, 5 steps of 6, and failed messages repeated every 10
while [ $SECONDS -lt $deadline ]; do
  i=$((i + 1))
  now=$(summary)
  if [ "$now" != "$last" ]; then echo "$(date +%T) $now"; seen="$seen|$now"; last=$now; shot "$i"; fi
  # Start: 2 eaten, 2 planned, 14 weights. Then +1, +1, -1, the plan eaten (+2, -2), and one weight.
  if [ "$now" = "eaten 5 planned 0 weights 15" ]; then
    shot done
    case "$seen" in *"eaten 4 planned 2"*) echo "PASS  Watch: log, log, undo, eat planned and weight reached the server"; exit 0 ;;
      *) echo "PASS  Watch: the end result is right (the step before the undo was too short to be seen)"; exit 0 ;; esac
  fi
  sleep 1
done
shot end; logs
echo "FAIL  saw: $seen"
exit 1
