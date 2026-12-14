#!/usr/bin/env bash
# Opens the built app and checks that it runs one core, and that the core goes with
# it: when the app quits (SIGTERM, which the app handles as Quit) and when the app
# is killed outright (SIGKILL, which it cannot handle). It also checks that the menu
# bar item uses the CC mark as a template image, and that a window opens and closes:
# SIGUSR1 has the app open the catalog's first screen and SIGUSR2 close every window.
# The app is regular while the window is open and an accessory after, and the same
# core still answers. The main menu has Close, Command-W, while the window is open, and
# the app says whether the Studio opened at launch: only while a board is paired. While
# none is, the onboarding opens instead, titled from the bundle's Onboarding.strings.
# Opened again with every window closed, as from Finder or the Dock, the app opens the Studio
# while a board is paired, and the onboarding while none is (CC-18): at step 1 on the first
# launch, with the onboarding never finished, and at step 2 on the second, with it finished.
# It sets the app's onboardingFinished for each launch, and puts it back as it found it.
#
#   app/scripts/smoke.sh "<path to CC for Mac.app>" [directory for a screen capture]
#
# With a directory, it captures the screen while the app runs, as menu-bar.png, and
# with the window open, as window-open.png, where the Dock shows the app's icon, and with
# the onboarding a reopen opened at step 2, as reopen-step-2.png, if macOS lets this
# process record the screen. Needs a logged-in session on an Apple
# silicon Mac. Quit CC for Mac first.
set -euo pipefail

app="${1:?usage: smoke.sh <path to CC for Mac.app> [directory for a screen capture]}"
capture_dir="${2:-}"
# The app's defaults, where the onboarding keeps whether it ran to its end.
domain=com.commitcycle.mac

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

# The app's log lines, from the unified log: with a process id, that process's only.
app_log() {
  local predicate='subsystem == "com.commitcycle.mac"'
  if [ -n "${1:-}" ]; then predicate="$predicate AND processID == $1"; fi
  log show --last 3m --style compact --predicate "$predicate" 2>/dev/null | tail -30 || true
}
# The lines of the app this run opened, and no other's: an app that ran in the last three
# minutes, the one restart-smoke.sh ran or an earlier run of this script, logs the same.
this_app_log() { app_log "$app_pid"; }

# The app says how it draws the menu bar item once it has launched.
menu_bar_icon_logged() { this_app_log | grep -q 'menu bar icon: template, 18x18 pt'; }
# And whether the Studio opened at launch: it opens only while a board is paired.
studio_launch_logged() {
  this_app_log | grep -q -e 'studio: no board is paired, so the window stays closed at launch' -e 'studio: opened at launch; boards paired: [1-9]'
}
# The onboarding opens at launch while no board is paired, at its first step, with every
# word its strings file holds: its title is the file's.
onboarding_launch_logged() {
  this_app_log | grep -q -e 'onboarding: opened at launch, titled Set up CC for Mac, at step 1 of 4, as no board is paired' -e 'studio: opened at launch; boards paired: [1-9]'
}
copy_incomplete_logged() { this_app_log | grep -q 'onboarding: Onboarding.strings lacks'; }
# Whether this launch found a board paired, as the app said at launch.
board_paired_logged() { this_app_log | grep -q 'studio: opened at launch; boards paired: [1-9]'; }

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

# What the app logs as a window opens and closes, and the core's answer after.
window_opened_logged() { this_app_log | grep -q 'window: opened specimen, .*; activation policy regular;'; }
# Close, Command-W, is in the main menu the app shows: as the window opens, and still
# when it is about to close, whatever SwiftUI did to its menu in between.
close_in_menu_logged() { this_app_log | grep -q 'window: opened specimen, .*; main menu .*; Close: Command-W'; }
close_still_in_menu_logged() { this_app_log | grep -q 'window: closing every window; main menu .*; Close: Command-W'; }
window_closed_logged() { this_app_log | grep -q 'window: closed every window; open: 0; activation policy accessory'; }
core_answered_logged() { this_app_log | grep -q 'core answered after the window closed: cc-core '; }

# A window opens and closes in the running app, which stays running with the same core.
check_window() {
  local core_pid
  core_pid="$(pgrep -x cc-core)"
  kill -USR1 "$app_pid"
  wait_for 100 window_opened_logged || fail "The app did not open a window, with the regular policy, 10 s after SIGUSR1."
  this_app_log | grep 'window: opened' | tail -1 || true
  close_in_menu_logged || fail "The main menu had no Close, Command-W, as the window opened."
  if [ -n "$capture_dir" ]; then
    sleep 2
    capture window-open.png
  fi
  kill -USR2 "$app_pid"
  wait_for 100 window_closed_logged || fail "The app did not close its window, back to an accessory, 10 s after SIGUSR2."
  close_still_in_menu_logged || fail "The main menu had lost Close, Command-W, by the time the window closed."
  this_app_log | grep 'window: closing every window' | tail -1 || true
  wait_for 100 core_answered_logged || fail "The core did not answer once the window had closed."
  this_app_log | grep -e 'window: closed' -e 'core answered after the window closed' | tail -2 || true
  running CCForMac || fail "The app stopped once its window closed."
  [ "$(pgrep -x cc-core)" = "$core_pid" ] || fail "The core changed while a window opened and closed."
  echo "A window opened and closed: the app was regular with it open and is an accessory again; core $core_pid still answers."
}

# A reopen, as opening the app again from Finder or the Dock: `open` without -n hands the
# app that runs a reopen, and starts no other. With every window closed, the app says what
# it chose, and opens it: the Studio while a board is paired; while none is, the onboarding,
# at step 2 once it ran to its end and at step 1 before (CC-18).
reopen_logged() { this_app_log | grep -q -F "reopen: $1; boards paired: "; }
onboarding_reopened_logged() {
  this_app_log | grep -q -F "onboarding: opened on a reopen, at step $1 of 4, as no board is paired; finished before: $2"
}
check_reopen() {
  local step="$1" finished choice
  finished=$([ "$step" = 2 ] && echo true || echo false)
  choice="the onboarding at step $step"
  if [ "$paired_at_launch" = 1 ]; then choice="the Studio"; fi
  open "$app"
  wait_for 100 reopen_logged "$choice" || fail "Opened again, with onboardingFinished $finished, the app did not choose $choice within 10 s."
  this_app_log | grep 'reopen: ' | tail -1 || true
  if [ "$paired_at_launch" = 0 ]; then
    wait_for 100 onboarding_reopened_logged "$step" "$finished" || fail "Opened again, the app did not open the onboarding at step $step."
    this_app_log | grep 'onboarding: opened on a reopen' | tail -1 || true
  fi
  [ "$(pgrep -x CCForMac | wc -l | tr -d ' ')" = 1 ] || fail "Opening the app again started another app."
  [ "$(pgrep -x cc-core | wc -l | tr -d ' ')" = 1 ] || fail "Opening the app again started another core."
  echo "Opened again with onboardingFinished $finished and every window closed: the app opened $choice."
}

# The onboarding's flag as this script found it, put back as it ends.
finished_before="$(defaults read "$domain" onboardingFinished 2>/dev/null || true)"
restore_finished() {
  case "$finished_before" in
    1) defaults write "$domain" onboardingFinished -bool true ;;
    0) defaults write "$domain" onboardingFinished -bool false ;;
    *) defaults delete "$domain" onboardingFinished 2>/dev/null || true ;;
  esac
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
trap restore_finished EXIT

for ending in TERM KILL; do
  app_pid=""
  paired_at_launch=0
  # The onboarding never finished for the first launch, and finished for the second.
  if [ "$ending" = TERM ]; then
    defaults delete "$domain" onboardingFinished 2>/dev/null || true
  else
    defaults write "$domain" onboardingFinished -bool true
  fi
  open -n "$app"
  wait_for 200 running cc-core || fail "No core 20 s after opening the app."
  cores="$(pgrep -x cc-core | wc -l | tr -d ' ')"
  [ "$cores" = 1 ] || fail "Expected one core, found $cores."
  app_pid="$(pgrep -x CCForMac)"
  wait_for 100 studio_launch_logged || fail "The app did not say whether the Studio opened at launch."
  if board_paired_logged; then paired_at_launch=1; fi
  if [ "$ending" = TERM ]; then
    wait_for 100 menu_bar_icon_logged || fail "The app did not log a template menu bar icon of 18x18 pt."
    this_app_log | grep 'studio: ' | tail -1 || true
    wait_for 100 onboarding_launch_logged || fail "No board is paired, and the onboarding did not open at launch with its title from Onboarding.strings."
    this_app_log | grep 'onboarding: ' | tail -1 || true
    copy_incomplete_logged && fail "The bundle's Onboarding.strings lacks words the onboarding shows."
    if [ -n "$capture_dir" ]; then
      mkdir -p "$capture_dir"
      sleep 1
      capture menu-bar.png
      capture_menu_open
      capture_dark_menu_bar
    fi
    check_window
    check_reopen 1
  else
    # Every window closed, then a reopen, with the onboarding finished.
    wait_for 100 onboarding_launch_logged || fail "The app did not open the onboarding, or the Studio, at its second launch."
    kill -USR2 "$app_pid"
    wait_for 100 window_closed_logged || fail "The app did not close its window, back to an accessory, 10 s after SIGUSR2."
    check_reopen 2
    if [ -n "$capture_dir" ]; then
      sleep 2
      capture reopen-step-2.png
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
