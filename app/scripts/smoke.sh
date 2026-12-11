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

if running cc-core || running CCForMac; then
  echo "A core or the app is already running. Quit CC for Mac first." >&2
  exit 1
fi

for ending in TERM KILL; do
  open -n "$app"
  wait_for 200 running cc-core || { echo "No core 20 s after opening the app." >&2; exit 1; }
  cores="$(pgrep -x cc-core | wc -l | tr -d ' ')"
  [ "$cores" = 1 ] || { echo "Expected one core, found $cores:" >&2; pgrep -lx cc-core >&2; exit 1; }
  app_pid="$(pgrep -x CCForMac)"
  echo "App $app_pid is running core $(pgrep -x cc-core). Sending the app SIG$ending."
  kill "-$ending" "$app_pid"
  wait_for 50 gone CCForMac || { echo "The app is still running 5 s after SIG$ending." >&2; exit 1; }
  wait_for 10 gone cc-core || { echo "The core outlived the app by more than 1 s:" >&2; pgrep -lx cc-core >&2; exit 1; }
  echo "SIG$ending: the app and its core are both gone."
done
