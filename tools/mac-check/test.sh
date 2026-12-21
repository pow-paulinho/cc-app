#!/usr/bin/env bash
# The test of tools/mac-check.sh, on Linux (CC-22). It runs the script as it is, in a checkout
# of stand-ins: the scripts its steps call (make-app.sh, the smoke scripts, capture.sh,
# compare.sh, check-no-keys.test.sh) and the Mac's commands it and they run (defaults, swift,
# swiftc, xcodebuild, codesign, bun, osascript, screencapture, security, sw_vers, …) are all
# tools/mac-check/standin.sh, which writes each call down and keeps the defaults in files.
#
# It checks that a run lists every step, writes its folder and report.md, skips what it must
# with the reason, runs the rest, and answers 0, 1 or 2 as the report says; and that it puts
# keyboard navigation and every other setting back as it found them after a pass, a failure, a
# skip, Ctrl-C (SIGINT) and SIGTERM, and ends what a step left running.
#
#   tools/mac-check/test.sh
set -uo pipefail

here="$(cd "$(dirname "$0")" && pwd)"
repo="$(cd "$here/../.." && pwd)"
work="$(mktemp -d)"
home="$work/home"
tree="$home/cc-app"
bin="$work/standins"
state="$work/state"
out="$work/out"
failures=0

cleanup() {
  # A stand-in app a failed check left running, by its path in the stand-in checkout.
  local pids
  pids="$(ps -A -o pid= -o args= 2>/dev/null | awk -v tree="$tree" 'index($0, tree "/build/") { print $1 }')"
  # shellcheck disable=SC2086 # the pids, one word each
  [ -z "$pids" ] || kill -KILL $pids 2>/dev/null
  rm -rf "$work"
}
trap cleanup EXIT

ok() { echo "ok - $*"; }
not_ok() {
  echo "not ok - $*"
  failures=$((failures + 1))
}
check() {
  local label="$1"
  shift
  if "$@"; then ok "$label"; else not_ok "$label"; fi
}
has() { grep -qF -- "$2" "$1"; }
lacks() { ! grep -qF -- "$2" "$1"; }

# A fresh stand-in checkout, stand-ins and state for each case.
fresh() {
  local name
  rm -rf "$home" "$bin" "$state"
  mkdir -p "$tree/tools/render" "$tree/tools/capture-menu" "$tree/app/scripts" "$tree/core" \
    "$tree/vendor/design-system/fonts" "$tree/app/Sources/CCStudioModel/Resources" "$bin" "$state"
  cp "$repo/tools/mac-check.sh" "$tree/tools/mac-check.sh"
  cp "$repo/core/package.json" "$tree/core/package.json"
  for name in make-app.sh restart-smoke.sh smoke.sh appearance-smoke.sh; do
    ln -s "$here/standin.sh" "$tree/app/scripts/$name"
  done
  ln -s "$here/standin.sh" "$tree/tools/check-no-keys.test.sh"
  ln -s "$here/standin.sh" "$tree/tools/capture-menu/capture.sh"
  ln -s "$here/standin.sh" "$tree/tools/render/compare.sh"
  for name in OFL-PlusJakartaSans.txt PlusJakartaSans-Light.ttf PlusJakartaSans-Medium.ttf \
    PlusJakartaSans-Regular.ttf PlusJakartaSans-SemiBold.ttf; do
    echo "$name" >"$tree/vendor/design-system/fonts/$name"
  done
  echo '"title" = "Set up CC for Mac";' >"$tree/app/Sources/CCStudioModel/Resources/Onboarding.strings"
  printf '%s\n' "/build/" >"$tree/.gitignore"
  if command -v git >/dev/null 2>&1; then
    (cd "$tree" && git init -q && git add -A &&
      git -c user.name=test -c user.email=test@example.com commit -q -m "the stand-in checkout") || true
  fi
  for name in defaults osascript swift swiftc xcodebuild xcode-select sw_vers uname bun codesign security \
    pgrep log plutil screencapture ditto open iconutil sips sample uuidgen jq mkfifo; do
    ln -s "$here/standin.sh" "$bin/$name"
  done
  ln -s "$(command -v bash)" "$bin/bash"
  printf '    "%s"\n' "/Users/owner/Library/Keychains/login.keychain-db" >"$state/keychains"
  : >"$state/calls.log"
}
# set_default <key> <-type value>…, read_default <key>: the global domain, as the stand-in keeps it.
standin_defaults() { STANDIN_STATE="$state" "$bin/defaults" "$@"; }
global() {
  local value
  if value="$(standin_defaults read -g "$1" 2>/dev/null)"; then
    echo "$(standin_defaults read-type -g "$1" | sed 's/^Type is //') $value"
  else
    echo absent
  fi
}
# mac_check <VAR=value…> [-- arguments]: the script in the stand-in checkout, in an environment of
# its own, its output in $out and its status in $status.
mac_check() {
  local vars=()
  while [ $# -gt 0 ] && [ "$1" != -- ]; do
    vars+=("$1")
    shift
  done
  [ $# -eq 0 ] || shift
  (cd "$tree" && env -i PATH="$bin:/usr/bin:/bin" HOME="$home" STANDIN_STATE="$state" \
    ${vars[@]+"${vars[@]}"} tools/mac-check.sh "$@") >"$out" 2>&1
  status=$?
}
run_folder() { find "$tree/build/mac-check" -mindepth 1 -maxdepth 1 -type d 2>/dev/null | sort | tail -1 | sed 's|$|/|'; }
row() { grep -F "| \`$2\`: " "$1"; }
result_is() { row "$1" "$2" | grep -qF "| $3"; }
steps() { "$tree/tools/mac-check.sh" --list | cut -f1; }
show_on_failure() {
  if [ "$failures" -gt "$1" ]; then
    echo "--- the script printed:"
    cat "$out"
    if [ -n "$(run_folder)" ] && [ -f "$(run_folder)report.md" ]; then
      echo "--- report.md:"
      cat "$(run_folder)report.md"
    fi
  fi
}

# The checks that take more than one command.
folder_shaped() {
  local shape='^([0-9a-f]{7,}|nogit)-[0-9]{8}T[0-9]{6}Z$'
  [[ "$(basename "$1")" =~ $shape ]]
}
names_versions() { has "$1" "macOS 26.1 (25B78)" && has "$1" "Xcode 26.1" && has "$1" "bun: 1.4.4"; }
names_commit() { grep -qE '^- Commit: ([0-9a-f]{40}|not a git checkout) on ' "$1"; }
holds_screens() {
  [ -f "$1/screens/index.json" ] && [ -d "$1/screens/menu" ] && [ -d "$1/screens/focus" ] &&
    [ -f "$1/screens/canary-default-light-minimum-live.png" ]
}
holds_captures() { [ -f "$1/capture/menu-bar.png" ] && [ -f "$1/capture/finder.png" ]; }
keyboard_as_wanted() { ! grep -q "keyboard navigation is" "$1"/logs/*.log; }
no_app_domain() { ! standin_defaults read com.commitcycle.mac >/dev/null 2>&1; }
gone() { [ -s "$1" ] && ! kill -0 "$(cat "$1")" 2>/dev/null; }
names_stray() { grep -qE 'smoke left .*CCForMac running \(pid [0-9]+\): ended' "$1"; }
prints_send_back() {
  local folder
  folder="$(run_folder)"
  folder="${folder%/}"
  grep -qxF "The run folder: $folder" "$1" &&
    grep -qxF "Send back $folder/report.md, and this line:" "$1" &&
    tail -1 "$1" | grep -q "^mac-check .* 24 passed, 0 failed, 0 skipped · exit 0$"
}
redacts_key() { has "$1" "ccm_<left out>" && lacks "$1" "ccm_0123456789abcdef0123456789abcdef"; }
note_has() { row "$1" "$2" | grep -qF -- "$3"; }
# skipped_after_running <report> <step> <reason>: it ran, for however long, and was skipped for the reason.
skipped_after_running() { row "$1" "$2" | grep -qE '[|] skipped [|] [0-9]+:[0-9]{2} [|] ' && note_has "$1" "$2" "| $3 |"; }
asks_only_whether() { ! grep -qE '^security .*(-w|-g)( |$)' "$1"; }

echo "# --dry-run lists every step, in order, and runs nothing"
fresh
before=$failures
mac_check -- --dry-run
check "it answers 0" [ "$status" = 0 ]
listed="$(grep -E '^[0-9]+\. [a-z0-9-]+: ' "$out" | sed -E 's/^[0-9]+\. ([a-z0-9-]+): .*/\1/' | xargs)"
check "it lists the steps --list names, in its order" [ "$listed" = "$(steps | xargs)" ]
check "it lists all 24" [ "$(echo "$listed" | wc -w | tr -d ' ')" = 24 ]
check "it shows what each step runs" has "$out" "app/scripts/smoke.sh \"\$APP\" \"\$OUT/capture\""
check "it calls no command" [ ! -s "$state/calls.log" ]
check "it writes no folder" [ ! -e "$tree/build" ]
show_on_failure "$before"

echo "# A pass, on a Mac whose owner has keyboard navigation on and dark mode"
fresh
before=$failures
standin_defaults write -g AppleKeyboardUIMode -int 2
standin_defaults write -g AppleInterfaceStyle -string Dark
mac_check
folder="$(run_folder)"
report="${folder}report.md"
check "it answers 0" [ "$status" = 0 ]
check "the folder is build/mac-check/<short sha>-<UTC time>" folder_shaped "$folder"
check "it wrote report.md" [ -f "$report" ]
for id in $(steps); do
  check "report.md says $id passed" result_is "$report" "$id" passed
  check "logs/$id.log is there" [ -f "${folder}logs/$id.log" ]
done
check "report.md says exit code 0" has "$report" "exit 0"
check "report.md names macOS, Xcode and bun" names_versions "$report"
check "report.md names the commit" names_commit "$report"
check "the pictures are in screens/, as CI's artifact held them" holds_screens "$folder"
check "the smoke test's and the Finder's captures are in capture/" holds_captures "$folder"
check "CC-for-Mac.zip is there" [ -s "${folder}CC-for-Mac.zip" ]
check "the catalog's pictures saw keyboard navigation off, the focus pictures and UI tests on" \
  keyboard_as_wanted "$folder"
check "keyboard navigation is on again, as the owner had it" [ "$(global AppleKeyboardUIMode)" = "integer 2" ]
check "the Mac is dark again, as the owner had it" [ "$(global AppleInterfaceStyle)" = "string Dark" ]
check "report.md says the appearance was put back" has "$report" "the Mac's appearance (AppleInterfaceStyle): not set at the end, put back to Dark"
check "the app's defaults, which the smoke test left, are gone" no_app_domain
check "what smoke.sh left running was ended" gone "$state/stray"
check "report.md names what it ended, by pid" names_stray "$report"
check "report.md shows the home folder only as ~" lacks "$report" "$home"
check "it prints the folder and the line to send back" prints_send_back "$out"
check "the step before CI's turns it on deleted keyboard navigation, as macOS starts" has "$state/calls.log" "defaults delete -g AppleKeyboardUIMode"
show_on_failure "$before"

echo "# A failure: make-app.sh fails"
fresh
before=$failures
mac_check STANDIN_FAIL=make-app.sh
folder="$(run_folder)"
report="${folder}report.md"
check "it answers 1" [ "$status" = 1 ]
check "make-app failed" result_is "$report" make-app failed
for id in bundle-executables bundle-fonts bundle-strings signatures restart-smoke core-answers smoke \
  appearance-smoke finder-icon capture-menu; do
  check "$id, which needs the app, is skipped" result_is "$report" "$id" "skipped | — | it needs what make-app makes, and make-app failed"
done
check "fonts-log, which needs smoke, is skipped" result_is "$report" fonts-log "skipped | — | it needs what smoke makes, and smoke skipped"
check "zip is skipped" result_is "$report" zip "skipped | — | make-app failed, and only a build that passed every step before this one is zipped"
for id in toolchain cores swift-tests render-build render-fonts render-catalog render-compare check-no-keys \
  keyboard-navigation render-focus ui-tests; do
  check "$id, which does not need the app, passed" result_is "$report" "$id" passed
done
check "report.md holds the end of make-app's log" has "$report" "make-app.sh: the stand-in fails, as asked, in ~/cc-app"
check "report.md leaves out the key's shape the log held" redacts_key "$report"
check "report.md shows the home folder only as ~" lacks "$report" "$home"
check "keyboard navigation is not set again, as before" [ "$(global AppleKeyboardUIMode)" = absent ]
show_on_failure "$before"

# interrupted <signal> <keyboard navigation before> <status>: a run ended by a signal while the
# UI tests run, with keyboard navigation on for them.
interrupted() {
  local signal="$1" seed="$2" want="$3" pid marker="$state/hanging-swift-ui-tests" waited=0
  echo "# $signal while the UI tests run"
  fresh
  before=$failures
  standin_defaults write -g AppleKeyboardUIMode -int "$seed"
  # A background job of a script ignores SIGINT, unless job control puts it in a group of its own,
  # as a terminal runs a command.
  set -m
  (cd "$tree" && exec env -i PATH="$bin:/usr/bin:/bin" HOME="$home" STANDIN_STATE="$state" \
    STANDIN_HANG=swift-ui-tests tools/mac-check.sh) >"$out" 2>&1 &
  pid=$!
  set +m
  while [ ! -s "$marker" ] && [ "$waited" -lt 600 ]; do
    sleep 0.1
    waited=$((waited + 1))
  done
  check "the UI tests started" [ -s "$marker" ]
  check "keyboard navigation was on while they ran" [ "$(global AppleKeyboardUIMode)" = "integer 2" ]
  kill "-$signal" "$pid"
  wait "$pid"
  status=$?
  folder="$(run_folder)"
  report="${folder}report.md"
  check "it answers $want" [ "$status" = "$want" ]
  check "keyboard navigation is back to $seed" [ "$(global AppleKeyboardUIMode)" = "integer $seed" ]
  check "report.md says ui-tests failed, ended by SIG$signal" result_is "$report" ui-tests "failed"
  check "report.md says why" note_has "$report" ui-tests "SIG$signal ended it"
  check "zip is skipped, the run being over" result_is "$report" zip "skipped | — | SIG$signal ended the run before this step"
  check "report.md says keyboard navigation was put back" has "$report" "keyboard navigation (AppleKeyboardUIMode): 2 at the end, put back to $seed"
  check "the UI tests' process is gone" gone "$marker"
  show_on_failure "$before"
}
interrupted INT 0 130
interrupted TERM 3 143

echo "# Skips: no Screen Recording, no Automation of System Events, macOS refusing a capture"
fresh
before=$failures
mac_check STANDIN_SCREEN=no STANDIN_AUTOMATION=no STANDIN_LEAVE_KEYCHAIN=1
folder="$(run_folder)"
report="${folder}report.md"
check "it answers 1: check-no-keys.test.sh died" [ "$status" = 1 ]
for id in render-catalog render-focus finder-icon; do
  check "$id is skipped for Screen Recording" result_is "$report" "$id" \
    "skipped | — | the terminal may not record the screen: allow it in System Settings › Privacy & Security › Screen Recording, then quit and reopen the terminal"
done
check "render-compare is skipped, as render-catalog was" result_is "$report" render-compare "skipped | — | it needs what render-catalog makes, and render-catalog skipped"
for id in appearance-smoke capture-menu; do
  check "$id is skipped for Automation" result_is "$report" "$id" \
    "skipped | — | the terminal may not control System Events: allow it in System Settings › Privacy & Security › Automation, System Events under the terminal"
done
check "smoke passed, and says macOS refused its capture" result_is "$report" smoke "passed"
check "smoke's note names the refusal" note_has "$report" smoke "its checks passed, and macOS refused a screen capture to this process."
check "the keychain search list is put back" [ "$(cat "$state/keychains")" = '    "/Users/owner/Library/Keychains/login.keychain-db"' ]
check "report.md says so" has "$report" "the keychain search list: put back as it was"
show_on_failure "$before"

echo "# Skips: capture.sh says macOS refused it"
fresh
before=$failures
mac_check STANDIN_CAPTURE_REFUSED=1
report="$(run_folder)report.md"
check "it answers 2: nothing failed, and a skip is not a pass" [ "$status" = 2 ]
check "capture-menu is skipped with macOS's refusal" skipped_after_running "$report" capture-menu \
  "macOS refused this run: System Events, which opens the menu (automation): not allowed: allow it in System Settings › Privacy & Security › Accessibility and Automation"
check "zip is skipped, as capture-menu was" result_is "$report" zip "skipped | — | capture-menu skipped"
check "report.md says exit code 2" has "$report" "Exit code 2: none failed, and 2 skipped; a skip is not a pass."
show_on_failure "$before"

echo "# Skips: a board is paired in this Mac user's Keychain"
fresh
before=$failures
mac_check STANDIN_PAIRED=1
report="$(run_folder)report.md"
check "it answers 2" [ "$status" = 2 ]
for id in restart-smoke smoke appearance-smoke capture-menu; do
  check "$id, which opens the app, is skipped" note_has "$report" "$id" "| skipped | — | this Mac user has a board paired with CC for Mac"
done
check "no step opened the app" lacks "$state/calls.log" "smoke.sh"
check "the Keychain was asked only whether a key is there, never for one" asks_only_whether "$state/calls.log"
show_on_failure "$before"

echo "# Skips: the app's own defaults are on this Mac"
fresh
before=$failures
standin_defaults write com.commitcycle.mac appearance -string dark
mac_check
report="$(run_folder)report.md"
check "smoke is skipped" note_has "$report" smoke "this Mac user holds CC for Mac's own settings (defaults com.commitcycle.mac)"
check "the app's appearance is as it was" [ "$(standin_defaults read com.commitcycle.mac appearance)" = dark ]
show_on_failure "$before"

echo "# Skips: bun is missing"
fresh
before=$failures
rm "$bin/bun"
mac_check
report="$(run_folder)report.md"
check "toolchain is skipped, and says what is missing" note_has "$report" toolchain "| skipped | — | bun 1.4.4 is not installed, or not on PATH"
check "cores is skipped for it too" note_has "$report" cores "| skipped | — | bun 1.4.4 is not installed"
check "swift-tests, which needs the cores, is skipped" result_is "$report" swift-tests "skipped | — | it needs what cores makes, and cores skipped"
check "render-build, which does not, passed" result_is "$report" render-build passed
mac_check -- --prebuilt-cores
report="$(run_folder)report.md"
check "with --prebuilt-cores, cores needs no bun, and fails for want of them" result_is "$report" cores failed
show_on_failure "$before"

echo "# --step runs one step, as CI runs it, and puts back what it changed"
fresh
before=$failures
mac_check -- --step keyboard-navigation
check "it answers 0" [ "$status" = 0 ]
check "it shows what the step printed" has "$out" "2"
check "it says what it put back" has "$out" "put back: keyboard navigation (AppleKeyboardUIMode): 2 at the end, put back to not set"
check "keyboard navigation is not set again" [ "$(global AppleKeyboardUIMode)" = absent ]
check "it writes no run folder" [ ! -e "$tree/build/mac-check" ]
mac_check -- --step render-catalog
check "--step needs no step before it: render-catalog answers RenderScreens' status" [ "$status" != 0 ]
mac_check STANDIN_PAIRED=1 -- --step capture-menu
check "--step skips what it must, and answers 2" [ "$status" = 2 ]
check "it says why" has "$out" "capture-menu is skipped: this Mac user has a board paired with CC for Mac"
mac_check -- --step no-such-step
check "--step with no such step answers 64" [ "$status" = 64 ]
show_on_failure "$before"

if [ "$failures" -gt 0 ]; then
  echo "tools/mac-check/test.sh: $failures checks failed."
  exit 1
fi
echo "tools/mac-check/test.sh: every check passed."
