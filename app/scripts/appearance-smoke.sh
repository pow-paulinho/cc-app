#!/usr/bin/env bash
# Checks the appearance in the built app (CC-15): a choice made in CC's menu applies to the
# open window at once, survives a restart, and System follows the Mac's setting.
#
#   app/scripts/appearance-smoke.sh "<path to CC for Mac.app>"
#
# It chooses through CC's menu, Appearance, with System Events, and reads which of the
# three choices the submenu checks; it quits the app (SIGTERM, which the app handles as
# Quit) and opens it again; and it switches the Mac to dark mode and back. The app logs
# each choice with how every open window draws right after it, and the Mac's appearance as
# it changes while System is chosen; this script reads those lines. At the end it puts
# back the Mac's appearance and the app's choice as it found them.
#
# A window is open throughout: the onboarding while no board is paired, the Studio while
# one is. Needs a logged-in session on an Apple silicon Mac where this process may drive
# System Events, as CI's runner allows. Quit CC for Mac first.
set -euo pipefail

app="${1:?usage: appearance-smoke.sh <path to CC for Mac.app>}"
domain=com.commitcycle.mac
app_pid=""
errors="$(mktemp)"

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
gone_pid() { ! kill -0 "$1" 2>/dev/null; }

# The lines of the app this script opened last, and of no other.
app_log() {
  log show --last 5m --style compact \
    --predicate "subsystem == \"$domain\" AND processID == $app_pid" 2>/dev/null || true
}
# matches <extended regular expression>: how many of the app's lines match it.
matches() { app_log | grep -c -E "$1" || true; }
more_than() { [ "$(matches "$2")" -gt "$1" ]; }
# expect <lines before> <extended regular expression> <what failed>: waits up to 10 s for
# the app to log one more line that matches than it had before the step, so that a line
# from an earlier step never stands in for this one's.
expect() {
  wait_for 100 more_than "$1" "$2" || fail "$3"
  app_log | grep -E "$2" | tail -1
}

# Every open window, by its screen, draws in this appearance: "windows: onboarding dark".
windows_draw() { echo "windows: [a-z-]+ $1(, [a-z-]+ $1)*\$"; }

system_events() { osascript -e "tell application \"System Events\" to $1"; }
mac_is_dark() { [ "$(system_events 'tell appearance preferences to get dark mode')" = true ]; }
set_mac_dark() { system_events "tell appearance preferences to set dark mode to $1" >/dev/null; }

# The Appearance submenu of CC's menu, as System Events names it.
submenu='menu 1 of menu item "Appearance" of menu 1 of menu bar item 1 of menu bar 2'

# choose <System|Light|Dark>: opens CC's menu, says which choice its Appearance submenu
# checks, then clicks the choice, which closes the menu. Clicking a menu bar item through
# System Events can block while the menu is open, so that click runs in the background.
choose() {
  : >"$errors"
  system_events 'tell process "CCForMac" to click menu bar item 1 of menu bar 2' >/dev/null 2>>"$errors" &
  local click=$!
  sleep 2
  system_events "tell process \"CCForMac\" to click menu item \"Appearance\" of menu 1 of menu bar item 1 of menu bar 2" \
    >/dev/null 2>>"$errors" || true
  sleep 1
  checked="$(osascript 2>>"$errors" <<EOF || true
tell application "System Events" to tell process "CCForMac"
  set checkedNames to ""
  repeat with anItem in menu items of $submenu
    set mark to value of attribute "AXMenuItemMarkChar" of anItem
    if mark is not missing value and mark is not "" then set checkedNames to checkedNames & name of anItem
  end repeat
  return checkedNames
end tell
EOF
)"
  echo "The Appearance submenu checks: ${checked:-nothing}."
  if ! system_events "tell process \"CCForMac\" to click menu item \"$1\" of $submenu" >/dev/null 2>>"$errors"; then
    system_events 'key code 53' >/dev/null 2>&1 || true
    fail "CC's menu has no Appearance submenu with $1 that System Events can click: $(head -c 400 "$errors")"
  fi
  wait_for 50 gone_pid "$click" || kill "$click" 2>/dev/null || true
}

# What the app's menu held, and its log, then fail.
fail() {
  echo "$1" >&2
  if [ -n "$app_pid" ] && kill -0 "$app_pid" 2>/dev/null; then
    echo "--- CC's menu, as System Events reads it" >&2
    system_events 'tell process "CCForMac" to get name of every menu item of menu 1 of menu bar item 1 of menu bar 2' >&2 2>&1 || true
  fi
  if [ -n "$app_pid" ]; then
    echo "--- the app's log" >&2
    app_log | tail -60 >&2
  fi
  exit 1
}

if running cc-core || running CCForMac; then
  echo "A core or the app is already running. Quit CC for Mac first." >&2
  exit 1
fi

# The Mac's appearance and the app's choice as this script found them, put back at the end.
was_dark=false
if mac_is_dark; then was_dark=true; fi
chosen_before="$(defaults read "$domain" appearance 2>/dev/null || true)"
finish() {
  if [ -n "$app_pid" ] && kill -0 "$app_pid" 2>/dev/null; then
    kill -TERM "$app_pid"
    wait_for 50 gone_pid "$app_pid" || kill -KILL "$app_pid" 2>/dev/null || true
  fi
  set_mac_dark "$was_dark" || true
  if [ -n "$chosen_before" ]; then
    defaults write "$domain" appearance -string "$chosen_before"
  else
    defaults delete "$domain" appearance 2>/dev/null || true
  fi
  rm -f "$errors"
}
trap finish EXIT

# open_app: opens the app and waits for it to say how it launched.
open_app() {
  open -n "$app"
  wait_for 200 running CCForMac || fail "The app did not start within 20 s."
  app_pid="$(pgrep -x CCForMac)"
  expect 0 "appearance: [a-z]+ at launch; " "The app did not say which appearance it launched with."
}

# From System, on a light Mac.
set_mac_dark false
defaults delete "$domain" appearance 2>/dev/null || true

open_app
expect 0 "appearance: system at launch; $(windows_draw light)" "With System chosen on a light Mac, the app's window did not draw light at launch."

# A choice applies to the open window at once: the app reads each window's appearance as
# soon as it has applied the choice, before anything else runs.
line="appearance: dark, chosen in CC's menu; $(windows_draw dark)"
before="$(matches "$line")"
choose Dark
expect "$before" "$line" "Dark, chosen in CC's menu, did not apply to the open window at once."
[ "$(defaults read "$domain" appearance)" = dark ] || fail "Dark was not kept in the app's defaults."

# It survives a restart: quit, open again, and the window draws dark from the start.
kill -TERM "$app_pid"
wait_for 50 gone_pid "$app_pid" || fail "The app was still running 5 s after SIGTERM."
wait_for 10 gone cc-core || fail "The core outlived the app by more than 1 s."
echo "The app quit."
open_app
expect 0 "appearance: dark at launch; $(windows_draw dark)" "Dark did not survive a restart: the window did not draw dark at launch."

# System follows the Mac's setting, which System Events switches to dark and back.
line="appearance: system, chosen in CC's menu; $(windows_draw light)"
before="$(matches "$line")"
choose System
[ "$checked" = Dark ] || fail "After the restart, the Appearance submenu checked ${checked:-nothing}, not Dark."
expect "$before" "$line" "System, chosen on a light Mac, did not draw the open window light."
line="appearance: system, and the Mac draws dark; $(windows_draw dark)"
before="$(matches "$line")"
set_mac_dark true
expect "$before" "$line" "With System chosen, the window did not follow the Mac to dark mode."
line="appearance: system, and the Mac draws light; $(windows_draw light)"
before="$(matches "$line")"
set_mac_dark false
expect "$before" "$line" "With System chosen, the window did not follow the Mac back to light."
[ "$(defaults read "$domain" appearance)" = system ] || fail "System was not kept in the app's defaults."

echo "The appearance applies to the open window at once, survives a restart, and System follows the Mac."
