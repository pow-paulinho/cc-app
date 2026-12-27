#!/usr/bin/env bash
# The test of tools/mac-check.sh, on Linux (CC-22). It runs the script as it is, in a checkout
# of stand-ins: the scripts its steps call (make-app.sh, the smoke scripts, capture.sh,
# compare.sh, check-no-keys.test.sh) and the Mac's commands it and they run (defaults, swift,
# swiftc, xcodebuild, codesign, bun, osascript, screencapture, security, sw_vers, …) are all
# tools/mac-check/standin.sh, which writes each call down and keeps the defaults in files.
#
# It checks that a run lists every step, writes its folder and report.md, skips what it must
# with the reason, runs the rest, and answers 0, 1 or 2 as the report says; that it puts
# keyboard navigation and every other setting back as it found them after a pass, a failure, a
# skip, Ctrl-C (SIGINT), SIGTERM and SIGHUP; that it ends, by pid, what a step left running and
# nothing that ran before the step; and that one run at a time holds the checkout.
#
#   tools/mac-check/test.sh
set -uo pipefail

here="$(cd "$(dirname "$0")" && pwd -P)"
repo="$(cd "$here/../.." && pwd -P)"
work="$(cd "$(mktemp -d)" && pwd -P)"
home="$work/home"
tree="$home/cc-app"
bin="$work/standins"
state="$work/state"
out="$work/out"
failures=0

cleanup() {
  # What a failed check left running from the stand-in checkout, by its path.
  local pids
  pids="$(ps -A -o pid= -o args= 2>/dev/null | awk -v tree="$tree" 'index($0, tree "/") { print $1 }')"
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
  for name in defaults osascript swift swiftc xcodebuild xcode-select sw_vers uname id caffeinate bun codesign \
    security pgrep log plutil screencapture ditto open iconutil sips sample uuidgen jq mkfifo otool; do
    ln -s "$here/standin.sh" "$bin/$name"
  done
  # The bash this test runs in, which the script and the stand-ins then run in too.
  ln -s "${BASH:-$(command -v bash)}" "$bin/bash"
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
run_folder() { find "$tree/build/mac-check" -mindepth 1 -maxdepth 1 -type d ! -name '.*' 2>/dev/null | sort | tail -1 | sed 's|$|/|'; }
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
    tail -1 "$1" | grep -q "^mac-check .* 25 passed, 0 failed, 0 skipped · exit 0$"
}
redacts_key() { has "$1" "ccm_<left out>" && lacks "$1" "ccm_0123456789abcdef0123456789abcdef"; }
redacts_token() { has "$1" "pair_<left out>" && lacks "$1" "pair_Zx9-Qw8_Lm7Kp6"; }
keychains_are() { [ "$(sed -e 's/^ *"//' -e 's/"$//' "$state/keychains" | xargs)" = "$*" ]; }
never_set_empty() { ! grep -qxE 'security list-keychains -d user -s ?' "$state/calls.log"; }
alive() { kill -0 "$1" 2>/dev/null; }
no_lock() { [ ! -e "$tree/build/mac-check/.lock" ]; }
# owner_process: a process of the owner's from the same checkout, started before the run.
owner_process() {
  mkdir -p "$tree/app/.build/debug"
  cp "${BASH:-$(command -v bash)}" "$tree/app/.build/debug/RenderScreens-owner"
  "$tree/app/.build/debug/RenderScreens-owner" -c 'while :; do sleep 1; done' </dev/null >/dev/null 2>&1 &
  owner=$!
}
note_has() { row "$1" "$2" | grep -qF -- "$3"; }
# skipped_after_running <report> <step> <reason>: it ran, for however long, and was skipped for the reason.
skipped_after_running() { row "$1" "$2" | grep -qE '[|] skipped [|] [0-9]+:[0-9]{2} [|] ' && note_has "$1" "$2" "| $3 |"; }
asks_only_whether() { ! grep -qE '^security .*(-w|-g)( |$)' "$1"; }

echo "# bash $BASH_VERSION runs this test, the script and the stand-ins"
echo "# --dry-run lists every step, in order, and runs nothing"
fresh
before=$failures
mac_check -- --dry-run
check "it answers 0" [ "$status" = 0 ]
listed="$(grep -E '^[0-9]+\. [a-z0-9-]+: ' "$out" | sed -E 's/^[0-9]+\. ([a-z0-9-]+): .*/\1/' | xargs)"
check "it lists the steps --list names, in its order" [ "$listed" = "$(steps | xargs)" ]
check "it lists all 25" [ "$(echo "$listed" | wc -w | tr -d ' ')" = 25 ]
check "it shows what each step runs" has "$out" "app/scripts/smoke.sh \"\$APP\" \"\$OUT/capture\""
check "it calls no command" [ ! -s "$state/calls.log" ]
check "it writes no folder" [ ! -e "$tree/build" ]
show_on_failure "$before"

echo "# A pass with --app-steps, on a Mac whose owner has keyboard navigation on, dark mode and Auto"
fresh
before=$failures
standin_defaults write -g AppleKeyboardUIMode -int 2
standin_defaults write -g AppleInterfaceStyle -string Dark
standin_defaults write -g AppleInterfaceStyleSwitchesAutomatically -bool true
owner_process
mac_check -- --app-steps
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
check "report.md says the steps that drive the desktop ran" has "$report" "The steps that drive the desktop: run"
check "the pictures are in screens/, as CI's artifact held them" holds_screens "$folder"
check "the smoke test's and the Finder's captures are in capture/" holds_captures "$folder"
check "CC-for-Mac.zip is there" [ -s "${folder}CC-for-Mac.zip" ]
check "the catalog's pictures saw keyboard navigation off, the focus pictures and UI tests on" \
  keyboard_as_wanted "$folder"
check "keyboard navigation is on again, as the owner had it" [ "$(global AppleKeyboardUIMode)" = "integer 2" ]
check "the Mac is dark again, as the owner had it" [ "$(global AppleInterfaceStyle)" = "string Dark" ]
check "report.md says the appearance was put back" has "$report" "the Mac's appearance: light at the end, put back to dark"
check "Auto is written back on" [ "$(global AppleInterfaceStyleSwitchesAutomatically)" = "boolean 1" ]
check "report.md says to choose Auto again" has "$report" "choose Auto again in System Settings › Appearance"
check "the app's defaults, which the smoke test left, are gone" no_app_domain
check "what smoke.sh left running, outside the script's processes, was ended" gone "$state/stray"
check "report.md names what it ended, by pid" names_stray "$report"
check "the owner's process from the same checkout, there before the run, still runs" alive "$owner"
check "report.md does not name it" lacks "$report" "RenderScreens-owner"
check "report.md shows the home folder only as ~" lacks "$report" "$home"
check "it prints the folder and the line to send back" prints_send_back "$out"
check "it says to run from a Mac user of its own, and leave the Mac alone" has "$out" "Run it from a Mac user of its own, an Administrator, and leave the Mac alone until it ends."
check "it says the pictures are whole-screen" has "$out" "take whole-screen pictures"
check "it prints the settings as it found them" has "$out" "keyboard navigation (AppleKeyboardUIMode): 2; defaults write -g AppleKeyboardUIMode -int 2"
check "logs/preflight.log holds them too" has "${folder}logs/preflight.log" "the keychain search list: \"/Users/owner/Library/Keychains/login.keychain-db\"; security list-keychains -d user -s \"/Users/owner/Library/Keychains/login.keychain-db\""
check "the step before CI's turns it on deleted keyboard navigation, as macOS starts" has "$state/calls.log" "defaults delete -g AppleKeyboardUIMode"
check "the logs leave out a token's shape" redacts_token "${folder}logs/render-build.log"
check "caffeinate kept the Mac awake while the run ran" grep -qE '^caffeinate -dimsu -w [0-9]+$' "$state/calls.log"
check "and ended with it" gone "$state/caffeinate"
check "the lock is gone" no_lock
kill -KILL "$owner" 2>/dev/null
show_on_failure "$before"

echo "# Without --app-steps: the steps that drive the desktop are skipped, and the owner's app's defaults stay"
fresh
before=$failures
mac_check STANDIN_OWNER_WRITES_DEFAULTS=1
report="$(run_folder)report.md"
check "it answers 2: a skip is not a pass" [ "$status" = 2 ]
for id in restart-smoke smoke appearance-smoke finder-icon capture-menu; do
  check "$id is skipped, and says how to run it" note_has "$report" "$id" "| skipped | — | it drives the desktop: it opens CC for Mac or the Finder, sends keys and clicks through System Events, changes dark mode or takes whole-screen pictures. It runs only with --app-steps (or CC_MAC_CHECK_DEDICATED_USER=1), in a Mac user of its own, an Administrator, with the Mac left alone |"
done
check "fonts-log is skipped, as smoke was" result_is "$report" fonts-log "skipped | — | it needs what smoke makes, and smoke skipped"
check "zip is skipped" result_is "$report" zip "skipped | — | restart-smoke skipped"
check "the other steps passed" result_is "$report" ui-tests passed
check "no step opened the app or the Finder" lacks "$state/calls.log" "smoke.sh"
check "nor took a whole-screen picture" lacks "$state/calls.log" "screencapture -x"
check "report.md says so" has "$report" "The steps that drive the desktop: skipped, as the run was not given --app-steps"
check "it says it cannot exit 0 so" has "$out" "Without --app-steps, the five steps that drive the desktop are skipped, so the run cannot exit 0."
check "the defaults the owner's own app wrote during the run are still there" \
  [ "$(standin_defaults read com.commitcycle.mac onboardingFinished)" = 1 ]
show_on_failure "$before"

echo "# A failure: make-app.sh fails"
fresh
before=$failures
mac_check STANDIN_FAIL=make-app.sh -- --app-steps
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
for id in toolchain cores herdr-core swift-tests render-build render-fonts render-catalog render-compare check-no-keys \
  keyboard-navigation render-focus ui-tests; do
  check "$id, which does not need the app, passed" result_is "$report" "$id" passed
done
check "report.md holds the end of make-app's log" has "$report" "make-app.sh: the stand-in fails, as asked, in ~/cc-app"
check "report.md leaves out the key's shape the log held" redacts_key "$report"
check "so does logs/make-app.log" redacts_key "${folder}logs/make-app.log"
check "report.md shows the home folder only as ~" lacks "$report" "$home"
check "keyboard navigation is not set again, as before" [ "$(global AppleKeyboardUIMode)" = absent ]
show_on_failure "$before"

echo "# A failure: herdr-core's fetch refuses what it got (CC-52)"
fresh
before=$failures
mac_check STANDIN_FAIL=fetch.ts
report="$(run_folder)report.md"
check "it answers 1" [ "$status" = 1 ]
check "herdr-core failed" result_is "$report" herdr-core failed
check "make-app, which bundles it, is skipped" result_is "$report" make-app "skipped | — | it needs what herdr-core makes, and herdr-core failed"
check "swift-tests, which does not need it, passed" result_is "$report" swift-tests passed
check "make-app.sh never ran" lacks "$state/calls.log" "make-app.sh"
show_on_failure "$before"

# interrupted <signal> <keyboard navigation before> <status> <step that hangs> <keychains: login or none>:
# a run with --app-steps ended by a signal while a step runs, on a dark Mac.
interrupted() {
  local signal="$1" seed="$2" want="$3" hang="$4" keychains="$5" pid marker waited=0 stopped=""
  local id="ui-tests"
  [ "$hang" = smoke.sh ] && id=smoke
  echo "# $signal while $id runs, with the keychain search list $keychains"
  fresh
  marker="$state/hanging-$hang"
  before=$failures
  standin_defaults write -g AppleKeyboardUIMode -int "$seed"
  standin_defaults write -g AppleInterfaceStyle -string Dark
  [ "$keychains" = login ] || : >"$state/keychains"
  # A background job of a script ignores SIGINT, unless job control puts it in a group of its own,
  # as a terminal runs a command. A test that was itself started from a background job begins
  # with SIGINT and SIGQUIT ignored, which the run would inherit and could not trap: perl puts
  # both back to their defaults before it starts the run (CC-66).
  set -m
  # shellcheck disable=SC2016
  (cd "$tree" && exec env -i PATH="$bin:/usr/bin:/bin" HOME="$home" STANDIN_STATE="$state" \
    STANDIN_HANG="$hang" /usr/bin/perl -e '$SIG{INT} = $SIG{QUIT} = "DEFAULT"; exec { $ARGV[0] } @ARGV or die "exec: $!\n"' \
    tools/mac-check.sh --app-steps) >"$out" 2>&1 &
  pid=$!
  set +m
  while [ ! -s "$marker" ] && [ "$waited" -lt 600 ]; do
    sleep 0.1
    waited=$((waited + 1))
  done
  check "$id started" [ -s "$marker" ]
  if [ "$id" = ui-tests ]; then
    check "keyboard navigation was on while they ran" [ "$(global AppleKeyboardUIMode)" = "integer 2" ]
  fi
  kill "-$signal" "$pid"
  waited=0
  while kill -0 "$pid" 2>/dev/null; do
    if [ "$waited" -ge 300 ]; then
      stopped=1
      kill -KILL "$pid" 2>/dev/null
      break
    fi
    sleep 0.1
    waited=$((waited + 1))
  done
  wait "$pid"
  status=$?
  check "it ended within 30 s of SIG$signal" [ -z "$stopped" ]
  folder="$(run_folder)"
  report="${folder}report.md"
  check "it answers $want" [ "$status" = "$want" ]
  check "keyboard navigation is back to $seed" [ "$(global AppleKeyboardUIMode)" = "integer $seed" ]
  check "the Mac is dark again" [ "$(global AppleInterfaceStyle)" = "string Dark" ]
  check "the app's defaults are gone" no_app_domain
  check "report.md says $id failed, ended by SIG$signal" result_is "$report" "$id" "failed"
  check "report.md says why" note_has "$report" "$id" "SIG$signal ended it"
  check "zip is skipped, the run being over" result_is "$report" zip "skipped | — | SIG$signal ended the run before this step"
  check "the step's process is gone" gone "$marker"
  check "what smoke.sh left running is gone" gone "$state/stray"
  check "the lock is gone" no_lock
  check "security never set an empty keychain search list" never_set_empty
  if [ "$keychains" = login ]; then
    check "the keychain search list is as it was" keychains_are "/Users/owner/Library/Keychains/login.keychain-db"
  else
    check "the keychain search list is still empty" [ ! -s "$state/keychains" ]
    check "report.md says it was left as it is" has "$report" "the keychain search list: security listed none at the start, so it was left as it is"
    check "capture-menu, which would leave the list holding its own keychain, is skipped" note_has "$report" capture-menu "security listed no keychain in this Mac user's search list at the start"
  fi
  show_on_failure "$before"
}
interrupted INT 0 130 swift-ui-tests login
interrupted TERM 3 143 swift-ui-tests none
interrupted HUP 2 129 smoke.sh login

echo "# Skips: no Screen Recording; a step leaves its keychain in the search list, and another is added"
fresh
before=$failures
mac_check STANDIN_SCREEN=no STANDIN_LEAVE_KEYCHAIN=1 STANDIN_ADD_KEYCHAIN=1 -- --app-steps
folder="$(run_folder)"
report="${folder}report.md"
check "it answers 1: check-no-keys.test.sh died" [ "$status" = 1 ]
for id in render-catalog render-focus finder-icon capture-menu; do
  check "$id is skipped for Screen Recording" result_is "$report" "$id" \
    "skipped | — | the terminal may not record the screen: allow it in System Settings › Privacy & Security › Screen Recording, then quit and reopen the terminal"
done
check "render-compare is skipped, as render-catalog was" result_is "$report" render-compare "skipped | — | it needs what render-catalog makes, and render-catalog skipped"
check "smoke passed, and says macOS refused its capture" result_is "$report" smoke "passed"
check "smoke's note names the refusal" note_has "$report" smoke "its checks passed, and macOS refused a screen capture to this process."
check "the run's own keychain is out of the search list, and the rest kept" \
  keychains_are /Users/owner/Library/Keychains/login.keychain-db /Users/owner/Library/Keychains/added-during-the-run.keychain-db
check "report.md says so" has "$report" "the keychain search list: the run's own keychains (check-no-keys.keychain-db) taken out, and the rest kept as it is"
show_on_failure "$before"

echo "# Skips: no Automation of System Events"
fresh
before=$failures
mac_check STANDIN_AUTOMATION=no -- --app-steps
report="$(run_folder)report.md"
check "it answers 2" [ "$status" = 2 ]
for id in smoke appearance-smoke capture-menu; do
  check "$id is skipped for Automation" result_is "$report" "$id" \
    "skipped | — | the terminal may not control System Events: allow it in System Settings › Privacy & Security › Automation, System Events under the terminal"
done
check "restart-smoke, which needs none, passed" result_is "$report" restart-smoke passed
show_on_failure "$before"

echo "# Skips: capture.sh says macOS refused it"
fresh
before=$failures
mac_check STANDIN_CAPTURE_REFUSED=1 -- --app-steps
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
mac_check STANDIN_PAIRED=1 -- --app-steps
report="$(run_folder)report.md"
check "it answers 2" [ "$status" = 2 ]
for id in restart-smoke smoke appearance-smoke capture-menu; do
  check "$id, which opens the app, is skipped" note_has "$report" "$id" "| skipped | — | this Mac user has a board paired with CC for Mac"
done
check "no step opened the app" lacks "$state/calls.log" "smoke.sh"
check "the Keychain was asked only whether a key is there, never for one" asks_only_whether "$state/calls.log"
show_on_failure "$before"

echo "# Skips: CC for Mac runs, in this Mac user or in another"
fresh
before=$failures
mac_check STANDIN_RUNNING=here -- --app-steps
report="$(run_folder)report.md"
check "smoke is skipped, as it runs in this Mac user" note_has "$report" smoke "| skipped | — | CC for Mac, or a core (CCForMac), is running in this Mac user: quit CC for Mac"
fresh
mac_check STANDIN_RUNNING=elsewhere -- --app-steps
report="$(run_folder)report.md"
check "smoke is skipped, as it runs in another Mac user, and says what to do" note_has "$report" smoke "is running in another Mac user, "
check "the reason says to quit it there or log that user out" note_has "$report" smoke "quit CC for Mac there, or log that user out"
show_on_failure "$before"

echo "# The owner opens CC for Mac while smoke runs: its defaults are left, and the app steps after it skip"
fresh
before=$failures
mac_check STANDIN_OWNER_OPENS_APP=1 -- --app-steps
report="$(run_folder)report.md"
check "smoke passed" result_is "$report" smoke passed
check "appearance-smoke is skipped, CC for Mac running" note_has "$report" appearance-smoke "is running in this Mac user"
check "the app's defaults are still there" standin_defaults read com.commitcycle.mac
check "report.md says why they were left" has "$report" "were left as they are: a CC for Mac this run did not start is running in this Mac user"
show_on_failure "$before"

echo "# Skips: the app's own defaults are on this Mac"
fresh
before=$failures
standin_defaults write com.commitcycle.mac appearance -string dark
mac_check -- --app-steps
report="$(run_folder)report.md"
check "smoke is skipped" note_has "$report" smoke "this Mac user holds CC for Mac's own settings (defaults com.commitcycle.mac)"
check "the app's appearance is as it was" [ "$(standin_defaults read com.commitcycle.mac appearance)" = dark ]
show_on_failure "$before"

echo "# Skips: this Mac user is not an Administrator"
fresh
before=$failures
mac_check STANDIN_STANDARD_USER=1 -- --app-steps
report="$(run_folder)report.md"
for id in restart-smoke smoke appearance-smoke check-no-keys capture-menu; do
  check "$id, which reads the unified log, is skipped" note_has "$report" "$id" "| skipped | — | it reads the unified log (log show), which takes an Administrator"
done
check "fonts-log is skipped, as smoke was" result_is "$report" fonts-log "skipped | — | it needs what smoke makes, and smoke skipped"
show_on_failure "$before"

echo "# Skips: the shell runs under Rosetta"
fresh
before=$failures
mac_check STANDIN_ARCH=x86_64 -- --app-steps
report="$(run_folder)report.md"
check "it answers 2" [ "$status" = 2 ]
for id in $(steps); do
  check "$id is skipped for it" note_has "$report" "$id" "| skipped | — | this shell runs as x86_64, not arm64"
done
show_on_failure "$before"

echo "# Xcode 26 or 27, with Swift 6 (CC-26): 27.3, as on the owner's Mac, passes; 25, 28 and Swift 5 are refused"
fresh
before=$failures
mac_check STANDIN_XCODE=27.3 STANDIN_SWIFT=6.4.4
report="$(run_folder)report.md"
check "with Xcode 27.3 and Swift 6.4.4, toolchain passed" result_is "$report" toolchain passed
for id in swift-tests render-build make-app ui-tests; do
  check "and $id, which needs Xcode, passed" result_is "$report" "$id" passed
done
check "report.md names Xcode 27.3" has "$report" "Xcode 27.3 Build version 27C47"
for xcode in 25.4 28.0; do
  fresh
  mac_check STANDIN_XCODE="$xcode"
  report="$(run_folder)report.md"
  for id in toolchain swift-tests render-build make-app ui-tests; do
    check "with Xcode $xcode, $id is skipped, and names the Xcodes it takes" note_has "$report" "$id" \
      "| skipped | — | the steps need Xcode 26 or 27, and xcode-select names Xcode ${xcode%%.*}: install Xcode 26 or 27, then run sudo xcode-select -s with its path"
  done
  check "with Xcode $xcode, report.md says no Xcode 26 or 27" has "$report" "missing: the steps need Xcode 26 or 27"
done
fresh
mac_check STANDIN_XCODE=27.3 STANDIN_SWIFT=5.10
report="$(run_folder)report.md"
for id in toolchain swift-tests ui-tests; do
  check "with Xcode 27.3 and Swift 5.10, $id is skipped, and says it needs Swift 6" note_has "$report" "$id" \
    "| skipped | — | the steps need Swift 6, and swift says Swift 5: select Xcode 26 or 27 with sudo xcode-select -s"
done
show_on_failure "$before"

echo "# Skips: bun is missing"
fresh
before=$failures
rm "$bin/bun"
mac_check
report="$(run_folder)report.md"
check "toolchain is skipped, and says what is missing" note_has "$report" toolchain "| skipped | — | bun 1.4.4 is not installed, or not on PATH"
check "cores is skipped for it too" note_has "$report" cores "| skipped | — | bun 1.4.4 is not installed"
check "and herdr-core, whose fetch runs on bun" note_has "$report" herdr-core "| skipped | — | bun 1.4.4 is not installed"
check "swift-tests, which needs the cores, is skipped" result_is "$report" swift-tests "skipped | — | it needs what cores makes, and cores skipped"
check "render-build, which does not, passed" result_is "$report" render-build passed
mac_check -- --prebuilt-cores
report="$(run_folder)report.md"
check "with --prebuilt-cores, cores needs no bun, and fails for want of them" result_is "$report" cores failed
check "but herdr-core's fetch still needs bun, and is skipped" note_has "$report" herdr-core "| skipped | — | bun 1.4.4 is not installed"
check "report.md says bun is missing, and needed for the fetch" has "$report" "bun: missing, and needed for herdr-core's fetch"
show_on_failure "$before"

echo "# --step runs one step, as CI runs it, and puts back what it changed"
fresh
before=$failures
mac_check -- --step keyboard-navigation
check "it answers 0" [ "$status" = 0 ]
check "it shows what the step printed" has "$out" "2"
check "it says what it put back" has "$out" "put back: keyboard navigation (AppleKeyboardUIMode): 2 at the end, put back to not set"
check "keyboard navigation is not set again" [ "$(global AppleKeyboardUIMode)" = absent ]
check "it writes no run folder" [ -z "$(run_folder)" ]
check "the lock is gone" no_lock
mac_check -- --step render-catalog
check "--step needs no step before it: render-catalog answers RenderScreens' status" [ "$status" != 0 ]
mac_check CC_MAC_CHECK_DEDICATED_USER=1 STANDIN_PAIRED=1 -- --step capture-menu
check "--step skips what it must, and answers 2" [ "$status" = 2 ]
check "it says why" has "$out" "capture-menu is skipped: this Mac user has a board paired with CC for Mac"
mac_check -- --step capture-menu
check "--step without the opt-in skips a step that drives the desktop" [ "$status" = 2 ]
check "it says how to run it" has "$out" "capture-menu is skipped: it drives the desktop"
mac_check -- --step no-such-step
check "--step with no such step answers 64" [ "$status" = 64 ]
show_on_failure "$before"

echo "# One run at a time: the lock"
fresh
before=$failures
mkdir -p "$tree/build/mac-check/.lock"
sleep 60 &
holder=$!
echo "$holder" >"$tree/build/mac-check/.lock/pid"
mac_check -- --step keyboard-navigation
check "a run another holds the lock of answers 75" [ "$status" = 75 ]
check "it says which" has "$out" "another run of the check (pid $holder) holds build/mac-check/.lock"
check "and changes nothing" [ "$(global AppleKeyboardUIMode)" = absent ]
check "it leaves the other's lock" [ -s "$tree/build/mac-check/.lock/pid" ]
kill "$holder" 2>/dev/null
wait "$holder" 2>/dev/null
mac_check -- --step keyboard-navigation
check "a lock whose run is gone is taken" [ "$status" = 0 ]
check "it says so" has "$out" "was left by pid $holder, which runs no more: taking it"
check "and is gone after" no_lock
show_on_failure "$before"

echo "# capture.sh, run from the check outside CI, refuses beside a paired board"
fresh
before=$failures
capture_status=0
env -i PATH="$bin:/usr/bin:/bin" HOME="$home" STANDIN_STATE="$state" CC_MAC_CHECK=1 STANDIN_PAIRED=1 \
  bash "$repo/tools/capture-menu/capture.sh" "$tree/CC for Mac.app" "$tree/stub" "$work/menu" >"$out" 2>&1 || capture_status=$?
check "it answers 1" [ "$capture_status" = 1 ]
check "it says why" has "$out" "capture-menu does not run beside a board paired with CC for Mac"
check "it asked the Keychain only whether a key is there" asks_only_whether "$state/calls.log"
check "it printed nothing of the key" lacks "$out" "login.keychain-db"
check "it made no keychain" lacks "$state/calls.log" "create-keychain"
show_on_failure "$before"

if [ "$failures" -gt 0 ]; then
  echo "tools/mac-check/test.sh: $failures checks failed."
  exit 1
fi
echo "tools/mac-check/test.sh: every check passed."
