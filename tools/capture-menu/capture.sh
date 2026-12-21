#!/usr/bin/env bash
# Captures CC's menu in the built app (CC-6), light and dark, in four states: while it reads
# a board for the first time, with the board's counts, when the board cannot be reached,
# and once the board no longer takes the key. Each capture is the whole screen with the
# menu open, beside the names System Events reads from the menu at that moment.
#
#   tools/capture-menu/capture.sh "<path to CC for Mac.app>" <stub board> <directory>
#
# It runs only on the CI runner (GITHUB_ACTIONS=true), or from tools/mac-check.sh (CC_MAC_CHECK=1),
# which runs it only with --app-steps, in a Mac user with no board paired and none of the app's
# defaults (CC-22); there it refuses itself too when the Keychain holds a key of the app's. It
# runs against the app's own menu, with no window open. The board is the stub board
# (core/test/stub-board-main.ts) on this machine's loopback, whose commands hold its answers,
# answer 503 and stop taking its key. Its key is the stub's own, never a real one: it goes into a
# keychain this script makes, which the user's search list holds only while the script runs, and
# which it deletes at the end, with the app, the stub and the Mac's appearance put back as they
# were.
#
# macOS may refuse this process what it needs: System Events (accessibility), the screen
# (screen recording), or the stub's key to the app (the Keychain). The script then says
# what was refused, in <directory>/refused.txt too, and exits 0: the hand-in shows the
# refusal and a person captures the menu on a Mac. It says so only when macOS did: when
# osascript wrote that it was not allowed, screencapture failed, or the app logged that the
# Keychain kept the key from it. Anything else that goes wrong is the app's, and fails:
# the menu with no section for the board, a core that never read it, a state not shown.
set -euo pipefail

app="${1:?usage: capture.sh <path to CC for Mac.app> <stub board> <directory>}"
stub_bin="${2:?usage: capture.sh <path to CC for Mac.app> <stub board> <directory>}"
out="${3:?usage: capture.sh <path to CC for Mac.app> <stub board> <directory>}"

app="$(cd "$(dirname "$app")" && pwd)/$(basename "$app")"

if [ "${GITHUB_ACTIONS:-}" != true ] && [ "${CC_MAC_CHECK:-}" != 1 ]; then
  echo "capture-menu runs only on the CI runner, or from tools/mac-check.sh: it puts a key in a keychain of its own and drives System Events." >&2
  exit 2
fi
if pgrep -x CCForMac >/dev/null || pgrep -x cc-core >/dev/null; then
  echo "A core or the app is already running. Quit CC for Mac first." >&2
  exit 1
fi
# Outside CI, never beside a board paired with the app: this asks the Keychain only whether such
# a key is there, and prints nothing of it.
if [ "${GITHUB_ACTIONS:-}" != true ] &&
  security find-generic-password -s com.commitcycle.mac.machine-key >/dev/null 2>&1; then
  echo "capture-menu does not run beside a board paired with CC for Mac: this Mac user's Keychain holds a key for it. Run the check from a Mac user of its own." >&2
  exit 1
fi

service=com.commitcycle.mac.machine-key
board=pow/cc-app
work="$(mktemp -d)"
keychain="$work/capture-menu.keychain-db"
password="capture-menu"
mkdir -p "$out"
refused="$out/refused.txt"
rm -f "$refused"
app_pid=""
stub_pid=""
was_dark=""
searched=()

# bounded <seconds> <command…>: the command, ended if it runs longer, so that nothing here
# can hold the job up: System Events waits two minutes on an app that does not answer.
bounded() {
  local limit="$1" end pid
  shift
  "$@" &
  pid=$!
  end=$((SECONDS + limit))
  while kill -0 "$pid" 2>/dev/null; do
    if [ "$SECONDS" -ge "$end" ]; then
      kill "$pid" 2>/dev/null
      wait "$pid" 2>/dev/null
      return 124
    fi
    sleep 0.2
  done
  wait "$pid"
}
system_events() { bounded 20 osascript -e "tell application \"System Events\" to $1"; }
step() { echo "$(date +%H:%M:%S) $*"; }
app_log() {
  [ -n "$app_pid" ] || return 0
  log show --last 10m --style compact --predicate "subsystem == \"com.commitcycle.mac\" AND processID == $app_pid" 2>/dev/null |
    tail -40 || true
}

cleanup() {
  set +e
  step "Putting everything back."
  if [ -n "$app_pid" ] && kill -0 "$app_pid" 2>/dev/null; then
    kill -TERM "$app_pid"
    for _ in $(seq 1 50); do kill -0 "$app_pid" 2>/dev/null || break; sleep 0.1; done
    kill -0 "$app_pid" 2>/dev/null && kill -KILL "$app_pid"
  fi
  # The stub's pipes, which a process started since may hold open too: it is ended, not waited for.
  exec 3>&- 4<&-
  if [ -n "$stub_pid" ]; then
    kill "$stub_pid" 2>/dev/null
    for _ in $(seq 1 30); do kill -0 "$stub_pid" 2>/dev/null || break; sleep 0.1; done
    kill -0 "$stub_pid" 2>/dev/null && kill -KILL "$stub_pid"
  fi
  if [ "${#searched[@]}" -gt 0 ]; then bounded 20 security list-keychains -d user -s "${searched[@]}"; fi
  bounded 20 security delete-keychain "$keychain" >/dev/null 2>&1
  [ -n "$was_dark" ] && system_events "tell appearance preferences to set dark mode to $was_dark" >/dev/null 2>&1
  rm -rf "$work"
  step "Put back: the app and the stub ended, the keychain deleted, the Mac's appearance as it was."
}
trap cleanup EXIT

# What osascript wrote when System Events did not do what it was asked, from the last check.
osa_err() { head -c 300 "$work/osa.err" 2>/dev/null || true; }
# Whether osascript wrote that macOS does not allow this process to drive the app: no
# assistive access, in words or as -25211, or no automation of System Events (-1743). A bare
# -1719 is not one: System Events gives it for an element that is not there, such as a menu
# bar item the app never showed or a menu that did not open ("Invalid index"), which is the
# app's, and fails.
osa_refused() { grep -q -i -E 'assistive access|not allowed|not authori[sz]ed|-1743|-25211' "$work/osa.err" 2>/dev/null; }
# Whether the app logged that the Keychain kept the stub's key from it.
keychain_refused() { app_log | grep -q -e 'was left out' -e 'did not list the keys'; }

# refuse <what macOS refused>: says so, keeps it beside the captures, and ends without failing.
refuse() {
  echo "macOS refused this run: $1" | tee "$refused" >&2
  echo "--- the app's log" >&2
  app_log >&2
  exit 0
}

fail() {
  echo "$1" >&2
  echo "--- the app's log" >&2
  app_log >&2
  exit 1
}

# System Events, which every capture needs: refused without automation; any other failure fails.
if ! was_dark="$(system_events 'tell appearance preferences to get dark mode' 2>"$work/osa.err")"; then
  was_dark=""
  osa_refused && refuse "System Events, which opens the menu (automation): $(osa_err)"
  fail "System Events did not say the Mac's appearance: $(osa_err)"
fi

# The stub board, through two pipes: its commands on 3, its answers on 4. Then its key, in a
# keychain of this script's own, which any app may read.
mkfifo "$work/stub.in" "$work/stub.out"
"$stub_bin" <"$work/stub.in" >"$work/stub.out" &
stub_pid=$!
exec 3>"$work/stub.in"
exec 4<"$work/stub.out"
IFS= read -r -t 20 hello <&4 || fail "The stub board said nothing."
printf '%s' "$hello" >"$work/hello.json"
base="$(plutil -extract base raw -o - "$work/hello.json")"
security create-keychain -p "$password" "$keychain"
security set-keychain-settings "$keychain"
security unlock-keychain -p "$password" "$keychain"
security add-generic-password -s "$service" -a "$board" -j "$base" -l "CC: $board" -A -T "$app" \
  -w "$(plutil -extract key raw -o - "$work/hello.json")" "$keychain"
rm -f "$work/hello.json"
# The app's ad hoc signature is its partition: without it, the Keychain would ask a person.
cdhash="$(codesign -dvvv "$app" 2>&1 | sed -n 's/^CDHash=//p' | head -1)"
security set-generic-password-partition-list -S "apple-tool:,apple:,unsigned:,cdhash:$cdhash" -s "$service" -a "$board" \
  -k "$password" "$keychain" >/dev/null 2>"$work/err" || echo "The partition list was not set: $(head -c 200 "$work/err")"
while IFS= read -r line; do
  line="${line#"${line%%[![:space:]]*}"}"
  line="${line//\"/}"
  [ -n "$line" ] && searched+=("$line")
done < <(security list-keychains -d user)
security list-keychains -d user -s ${searched[@]+"${searched[@]}"} "$keychain"

# stub <command>: one of the stub's commands; it answers {"ok":true}.
stub() {
  printf '%s\n' "$1" >&3
  local answer
  IFS= read -r -t 10 answer <&4 || fail "The stub board did not answer $1."
  [ "$answer" = '{"ok":true}' ] || fail "The stub board answered $1 with $answer."
}

# board_reads: how many requests to the board's routes the stub has had.
board_reads() {
  printf '%s\n' '{"requests":true}' >&3
  local answer
  IFS= read -r -t 10 answer <&4 || fail "The stub board did not list its requests."
  printf '%s' "$answer" | grep -o '"/v1/pow/cc-app/' | wc -l | tr -d ' '
}

# menu_names: the names of the menu's items, the menu opened and closed again. Clicking a
# menu bar item through System Events can block while the menu is open, so the click runs
# in the background and Escape closes the menu.
menu_names() {
  system_events 'tell process "CCForMac" to click menu bar item 1 of menu bar 2' >/dev/null 2>>"$work/osa.err" &
  local click=$!
  sleep 1.5
  system_events 'tell process "CCForMac" to get name of every menu item of menu 1 of menu bar item 1 of menu bar 2' 2>>"$work/osa.err" || true
  system_events 'key code 53' >/dev/null 2>>"$work/osa.err" || true
  wait "$click" || true
}

# shows <text>: the menu holds an item that starts with the text.
shows() { menu_names | tr ',' '\n' | sed 's/^ *//' | grep -q -F -- "$1"; }

# capture <state>: the menu open, light then dark, into <state>-light.png and
# <state>-dark.png, with the names of its items beside them.
capture() {
  local appearance dark click
  for appearance in light dark; do
    if [ "$appearance" = dark ]; then dark=true; else dark=false; fi
    system_events "tell appearance preferences to set dark mode to $dark" >/dev/null
    sleep 1
    system_events 'tell process "CCForMac" to click menu bar item 1 of menu bar 2' >/dev/null 2>>"$work/osa.err" &
    click=$!
    sleep 1.5
    system_events 'tell process "CCForMac" to get name of every menu item of menu 1 of menu bar item 1 of menu bar 2' \
      >"$out/$1-$appearance.txt" 2>>"$work/osa.err" || true
    if ! screencapture -x "$out/$1-$appearance.png" 2>"$work/capture.err"; then
      system_events 'key code 53' >/dev/null 2>&1 || true
      refuse "a screen capture (screen recording): $(head -c 300 "$work/capture.err")"
    fi
    system_events 'key code 53' >/dev/null 2>>"$work/osa.err" || true
    wait "$click" || true
    step "$1, $appearance: $(cat "$out/$1-$appearance.txt")"
  done
  system_events 'tell appearance preferences to set dark mode to false' >/dev/null
}

# wait_until <seconds> <text>: until the menu shows an item that starts with the text.
wait_until() {
  local end=$((SECONDS + $1))
  while [ "$SECONDS" -lt "$end" ]; do
    if shows "$2"; then return 0; fi
    sleep 3
  done
  return 1
}

# Loading: the stub holds every answer, so the first read is under way when the menu opens.
step "Opening the app, the stub board holding its answers."
stub '{"hold":true}'
open -n "$app"
for _ in $(seq 1 200); do pgrep -x CCForMac >/dev/null && break; sleep 0.1; done
app_pid="$(pgrep -x CCForMac || true)"
[ -n "$app_pid" ] || fail "The app did not start."
# The Studio opens at launch while a board is paired: close it, so the menu is read with no
# window open.
for _ in $(seq 1 30); do app_log | grep -q 'studio: opened at launch' && break; sleep 0.5; done
app_log | grep 'studio: ' | tail -1 || true
kill -USR2 "$app_pid"
sleep 1
if keychain_refused; then
  refuse "the stub's key to the app (the Keychain): $(app_log | grep -e 'was left out' -e 'did not list the keys' | tail -1)"
fi
: >"$work/osa.err"
if ! shows "$board"; then
  if osa_refused; then refuse "the menu's items to System Events (accessibility): $(osa_err)"; fi
  fail "The menu has no section for $board.$([ -s "$work/osa.err" ] && echo " System Events said: $(osa_err)")"
fi
# The core reads the board with the key the app hands it, at once.
reads=0
for _ in $(seq 1 20); do
  reads="$(board_reads)"
  [ "${reads:-0}" -gt 0 ] && break
  sleep 0.5
done
if [ "${reads:-0}" -eq 0 ]; then
  if keychain_refused; then
    refuse "the stub's key to the app (the Keychain): $(app_log | grep -e 'was left out' -e 'did not list the keys' | tail -1)"
  fi
  fail "The core never read the board, and the app logged no refusal of the Keychain."
fi
shows "Reading for the first time" || fail "With the board's answers held, the menu did not say it reads the board for the first time."
capture loading

# Counts: the answers come; the core reads the board, then follows its events feed.
step "The stub board answers."
stub '{"hold":false}'
wait_until 30 "1 request · 1 in review · 2 working" || fail "The menu never showed the board's parts."
capture counts

# Cannot be reached: every answer is a 503 from now, and the next refresh fails.
step "The stub board answers 503."
stub '{"down":true}'
wait_until 75 "Cannot be reached · last good read at" || fail "The menu never said the board cannot be reached."
shows "1 request · 1 in review · 2 working" || fail "The menu dropped the board's last counts once it could not reach it."
capture unreachable

# Not paired any more: the board stops taking the key.
step "The stub board stops taking the key."
stub '{"revoke":true}'
wait_until 75 "Not paired any more" || fail "The menu never said the board is not paired any more."
capture not-paired

if [ -s "$work/osa.err" ]; then echo "System Events said: $(head -c 400 "$work/osa.err")"; fi
ls -l "$out"
