#!/usr/bin/env bash
# Checks the appearance in the built app (CC-15): a choice made in Settings applies to every
# open window at once, survives a restart, and System follows the Mac's setting. Settings'
# General tab is where the appearance is chosen since CC-77, not CC's menu.
#
#   app/scripts/appearance-smoke.sh "<path to CC for Mac.app>"
#
# It opens Settings from CC's menu, Settings…, with System Events, and chooses by clicking
# the appearance's card on its General tab; it quits the app (SIGTERM, which the app handles
# as Quit), opens it again, and opens Settings with Command-comma from the app's open window;
# and it switches the Mac to dark mode and back. The app logs each choice with how every open
# window draws right after it, what General shows as Settings opens, and the Mac's appearance
# as it changes while System is chosen; this script reads those lines. At the end it puts
# back the Mac's appearance and the app's choice as it found them.
#
# A window is open throughout: the onboarding while no board is paired, the Studio while
# one is, and Settings once it opens. Needs a logged-in session on an Apple silicon Mac where
# this process may drive System Events, as CI's runner allows. Quit CC for Mac first.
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

# open_settings_from_the_menu: opens CC's menu and clicks Settings…, which closes the menu.
# Clicking a menu bar item through System Events can block while the menu is open, so that
# click runs in the background.
open_settings_from_the_menu() {
  : >"$errors"
  system_events 'tell process "CCForMac" to click menu bar item 1 of menu bar 2' >/dev/null 2>>"$errors" &
  local click=$!
  sleep 2
  if ! system_events 'tell process "CCForMac" to click menu item "Settings…" of menu 1 of menu bar item 1 of menu bar 2' \
    >/dev/null 2>>"$errors"; then
    system_events 'key code 53' >/dev/null 2>&1 || true
    fail "CC's menu has no Settings… that System Events can click: $(head -c 400 "$errors")"
  fi
  wait_for 50 gone_pid "$click" || kill "$click" 2>/dev/null || true
}

# open_settings_with_the_keys: brings the app forward and presses Command-comma, which the
# main menu answers while any of the app's windows is open.
open_settings_with_the_keys() {
  system_events 'tell process "CCForMac" to set frontmost to true' >/dev/null
  sleep 1
  system_events 'keystroke "," using command down' >/dev/null
}

# click_card <System|Light|Dark>: clicks the appearance's card on Settings' General tab, a
# button VoiceOver names as the card does.
click_card() {
  osascript >/dev/null 2>>"$errors" <<EOF
tell application "System Events" to tell process "CCForMac"
  set found to missing value
  repeat with anElement in (entire contents of window "Settings")
    try
      if role of anElement is "AXButton" and (description of anElement is "$1" or name of anElement is "$1") then
        set found to anElement
        exit repeat
      end if
    end try
  end repeat
  if found is missing value then error "Settings has no button named $1."
  click found
end tell
EOF
}

# choose <System|Light|Dark>: clicks the card, three times at most a second apart, while the
# window that has just opened builds what System Events reads of it.
choose() {
  : >"$errors"
  for _ in 1 2 3; do
    if click_card "$1"; then return 0; fi
    sleep 1
  done
  fail "Settings' General tab has no $1 that System Events can click: $(head -c 400 "$errors")"
}

# What the app's menu held, and its log, then fail.
fail() {
  echo "$1" >&2
  if [ -n "$app_pid" ] && kill -0 "$app_pid" 2>/dev/null; then
    echo "--- CC's menu, as System Events reads it" >&2
    system_events 'tell process "CCForMac" to get name of every menu item of menu 1 of menu bar item 1 of menu bar 2' >&2 2>&1 || true
    echo "--- the app's windows, as System Events reads them" >&2
    system_events 'tell process "CCForMac" to get name of every window' >&2 2>&1 || true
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

# Settings… in CC's menu opens Settings at General, which shows System chosen.
line="settings: opened at general; General shows system chosen"
before="$(matches "$line")"
open_settings_from_the_menu
expect "$before" "$line" "Settings…, in CC's menu, did not open Settings at General with System chosen."

# A choice applies to every open window at once: the app reads each window's appearance as
# soon as it has applied the choice, before anything else runs.
line="appearance: dark, chosen in Settings; $(windows_draw dark)"
before="$(matches "$line")"
choose Dark
expect "$before" "$line" "Dark, chosen in Settings, did not apply to every open window at once."
[ "$(defaults read "$domain" appearance)" = dark ] || fail "Dark was not kept in the app's defaults."

# It survives a restart: quit, open again, and the window draws dark from the start.
kill -TERM "$app_pid"
wait_for 50 gone_pid "$app_pid" || fail "The app was still running 5 s after SIGTERM."
wait_for 10 gone cc-core || fail "The core outlived the app by more than 1 s."
echo "The app quit."
open_app
expect 0 "appearance: dark at launch; $(windows_draw dark)" "Dark did not survive a restart: the window did not draw dark at launch."

# Command-comma, from the app's open window, opens Settings at General, which shows Dark.
line="settings: opened at general; General shows dark chosen"
before="$(matches "$line")"
open_settings_with_the_keys
expect "$before" "$line" "After the restart, Command-comma did not open Settings at General with Dark chosen."

# System follows the Mac's setting, which System Events switches to dark and back.
line="appearance: system, chosen in Settings; $(windows_draw light)"
before="$(matches "$line")"
choose System
expect "$before" "$line" "System, chosen on a light Mac, did not draw every open window light."
line="appearance: system, and the Mac draws dark; $(windows_draw dark)"
before="$(matches "$line")"
set_mac_dark true
expect "$before" "$line" "With System chosen, the windows did not follow the Mac to dark mode."
line="appearance: system, and the Mac draws light; $(windows_draw light)"
before="$(matches "$line")"
set_mac_dark false
expect "$before" "$line" "With System chosen, the windows did not follow the Mac back to light."
[ "$(defaults read "$domain" appearance)" = system ] || fail "System was not kept in the app's defaults."

echo "The appearance chosen in Settings applies to every open window at once, survives a restart, and System follows the Mac."
