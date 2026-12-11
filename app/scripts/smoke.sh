#!/usr/bin/env bash
# Opens the built app and checks that it runs one core, and that the core goes with
# it: when the app quits (SIGTERM, which the app handles as Quit) and when the app
# is killed outright (SIGKILL, which it cannot handle). It also checks that the menu
# bar item uses the CC mark as a template image.
#
#   app/scripts/smoke.sh "<path to CC for Mac.app>" [directory for a screen capture]
#
# With a directory, it captures the screen while the app runs, as menu-bar.png, if
# macOS lets this process record the screen. Needs a logged-in session on an Apple
# silicon Mac. Quit CC for Mac first.
set -euo pipefail

app="${1:?usage: smoke.sh <path to CC for Mac.app> [directory for a screen capture]}"
capture_dir="${2:-}"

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

# The app says how it draws the menu bar item once it has launched.
menu_bar_icon_logged() { app_log | grep -q 'menu bar icon: template, 18x18 pt'; }

# capture <file>: the whole screen into the capture directory, if macOS allows it.
capture() {
  if screencapture -x "$capture_dir/$1" 2>/dev/null; then
    echo "Captured the screen into $capture_dir/$1."
  else
    echo "macOS refused a screen capture to this process."
  fi
}

# The item's menu, open. Clicking a menu bar item through System Events can block
# while the menu is open, so the click runs in the background and Escape closes the
# menu. macOS may refuse this process the accessibility it needs; that is reported.
capture_menu_open() {
  local errors="$capture_dir/menu-open.err"
  osascript -e 'tell application "System Events" to tell process "CCForMac" to click menu bar item 1 of menu bar 2' >/dev/null 2>"$errors" &
  local click=$!
  sleep 2
  capture menu-open.png
  osascript -e 'tell application "System Events" to key code 53' >/dev/null 2>>"$errors" || true
  wait_for 50 gone_pid "$click" || kill "$click" 2>/dev/null || true
  if [ -s "$errors" ]; then echo "Opening the menu: $(head -c 300 "$errors")"; fi
}
gone_pid() { ! kill -0 "$1" 2>/dev/null; }

# The menu bar in dark mode, where the template image turns white, then light again.
capture_dark_menu_bar() {
  if osascript -e 'tell application "System Events" to tell appearance preferences to set dark mode to true' >/dev/null 2>&1; then
    sleep 2
    capture menu-bar-dark.png
    osascript -e 'tell application "System Events" to tell appearance preferences to set dark mode to false' >/dev/null 2>&1 || true
  else
    echo "macOS refused this process the switch to dark mode."
  fi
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
  if [ "$ending" = TERM ]; then
    wait_for 100 menu_bar_icon_logged || fail "The app did not log a template menu bar icon of 18x18 pt."
    if [ -n "$capture_dir" ]; then
      mkdir -p "$capture_dir"
      sleep 1
      capture menu-bar.png
      capture_menu_open
      capture_dark_menu_bar
    fi
  fi
  echo "App $app_pid is running core $(pgrep -x cc-core). Sending the app SIG$ending."
  kill "-$ending" "$app_pid"
  wait_for 50 gone CCForMac || fail "The app is still running 5 s after SIG$ending."
  wait_for 10 gone cc-core || fail "The core outlived the app by more than 1 s."
  echo "SIG$ending: the app and its core are both gone."
done

echo "--- the app's log"
app_log
