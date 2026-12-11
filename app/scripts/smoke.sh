#!/usr/bin/env bash
# Opens the built app and checks that it runs one core, and that the core goes with
# it: when the app quits (SIGTERM, which the app handles as Quit) and when the app
# is killed outright (SIGKILL, which it cannot handle).
#
#   app/scripts/smoke.sh "<path to CC for Mac.app>"
#
# Needs a logged-in session on an Apple silicon Mac. Quit CC for Mac first.
set -euo pipefail

app="${1:?usage: smoke.sh <path to CC for Mac.app>}"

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

# The app's own log lines, from the unified log.
app_log() {
  log show --last 3m --style compact --predicate 'subsystem == "com.commitcycle.mac"' 2>/dev/null | tail -30 || true
}

# What a stuck app was doing, then fail.
fail() {
  echo "$1" >&2
  echo "--- processes" >&2
  pgrep -lx CCForMac >&2 || true
  pgrep -lx cc-core >&2 || true
  if [ -n "${app_pid:-}" ] && kill -0 "$app_pid" 2>/dev/null; then
    echo "--- the app's main thread" >&2
    trace="$(mktemp)"
    sample "$app_pid" 1 -file "$trace" >/dev/null 2>&1 || true
    sed -n '/^Call graph:/,/^$/p' "$trace" | head -60 >&2 || true
  fi
  echo "--- the app's log" >&2
  app_log >&2
  exit 1
}

if running cc-core || running CCForMac; then
  echo "A core or the app is already running. Quit CC for Mac first." >&2
  exit 1
fi

for ending in TERM KILL; do
  app_pid=""
  open -n "$app"
  wait_for 200 running cc-core || fail "No core 20 s after opening the app."
  cores="$(pgrep -x cc-core | wc -l | tr -d ' ')"
  [ "$cores" = 1 ] || fail "Expected one core, found $cores."
  app_pid="$(pgrep -x CCForMac)"
  echo "App $app_pid is running core $(pgrep -x cc-core). Sending the app SIG$ending."
  kill "-$ending" "$app_pid"
  wait_for 50 gone CCForMac || fail "The app is still running 5 s after SIG$ending."
  wait_for 10 gone cc-core || fail "The core outlived the app by more than 1 s."
  echo "SIG$ending: the app and its core are both gone."
done

echo "--- the app's log"
app_log
