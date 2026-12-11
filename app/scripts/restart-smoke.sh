#!/usr/bin/env bash
# Opens the built app, kills its core, and checks that the app starts another (CC-2):
# three times, and then, at the fourth death within the minute, that it gives up and
# says why, and keeps running. Quits the app at the end.
#
#   app/scripts/restart-smoke.sh "<path to CC for Mac.app>"
#
# Needs a logged-in session on an Apple silicon Mac. Quit CC for Mac first.
set -euo pipefail

app="${1:?usage: restart-smoke.sh <path to CC for Mac.app>}"

# wait_for <tenths of a second> <command...>: succeeds as soon as the command does.
wait_for() {
  local tenths="$1"
  shift
  for _ in $(seq 1 "$tenths"); do
    if "$@"; then return 0; fi
    sleep 0.1
  done
  return 1
}
running() { pgrep -x "$1" >/dev/null; }
gone() { ! pgrep -x "$1" >/dev/null; }
# A core runs, and it is not the one given.
another_core() {
  local now
  now="$(pgrep -x cc-core || true)"
  [ -n "$now" ] && [ "$now" != "$1" ]
}
app_log() {
  log show --last 3m --style compact --predicate 'subsystem == "com.commitcycle.mac"' 2>/dev/null | tail -30 || true
}
fail() {
  echo "$1" >&2
  echo "--- processes" >&2
  pgrep -lx CCForMac >&2 || true
  pgrep -lx cc-core >&2 || true
  echo "--- the app's log" >&2
  app_log >&2
  [ -n "${app_pid:-}" ] && kill -KILL "$app_pid" 2>/dev/null || true
  exit 1
}

if running cc-core || running CCForMac; then
  echo "A core or the app is already running. Quit CC for Mac first." >&2
  exit 1
fi

open -n "$app"
wait_for 200 running cc-core || fail "No core 20 s after opening the app."
app_pid="$(pgrep -x CCForMac)"

for restart in 1 2 3; do
  core="$(pgrep -x cc-core)"
  kill -KILL "$core"
  wait_for 100 another_core "$core" || fail "No new core 10 s after core $core was killed."
  cores="$(pgrep -x cc-core | wc -l | tr -d ' ')"
  [ "$cores" = 1 ] || fail "Expected one core after restart $restart, found $cores."
  echo "Restart $restart: core $core was killed, and the app started core $(pgrep -x cc-core)."
done

core="$(pgrep -x cc-core)"
kill -KILL "$core"
sleep 3
gone cc-core || fail "The app started a fifth core within the minute."
running CCForMac || fail "The app stopped when it gave up on its core."
app_log | grep -q "started again 3 times in a minute" || fail "The app gave up without saying why."
echo "The fourth death within the minute: no core runs, the app runs on and says why."

kill -TERM "$app_pid"
wait_for 50 gone CCForMac || fail "The app is still running 5 s after SIGTERM."
echo "--- the app's log"
app_log
