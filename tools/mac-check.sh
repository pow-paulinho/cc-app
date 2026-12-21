#!/usr/bin/env bash
# The Mac check in one command (CC-22). There is no CI: a merge goes in on the Linux checks,
# and the owner runs this on their Mac afterwards. It runs what CI's App on macOS job ran, in
# the same order, a step at a time, and writes one folder a run:
#
#   build/mac-check/<short sha>-<UTC time>/
#     report.md        what to send back: the commit, macOS, Xcode and bun; each step's result,
#                      passed, failed or skipped and why, and its time; the last 40 lines of each
#                      failed step's log. Nothing secret, and the home folder only as ~.
#     logs/<step>.log  each step's whole output
#     screens/         the pictures, as CI's screens artifact held them: the catalog, the canary's
#                      live captures, menu/ and focus/
#     capture/         the smoke test's screen captures and the Finder's, as CI's menu-bar-capture
#                      artifact held them
#     CC-for-Mac.zip   the app, zipped only when every step before it passed
#
# From the repository root:
#
#   tools/mac-check.sh                every step, in order
#   tools/mac-check.sh --dry-run      every step, in order, with what it runs; nothing runs
#   tools/mac-check.sh --step <name>  one step, as CI's job runs it, its output here and no
#                                     report; it answers with the step's status, 2 when skipped
#   tools/mac-check.sh --list         a step a line: its name, CI's timeout in minutes or -, its title
#   --prebuilt-cores                  take the core and the stub board already in core/dist and
#                                     build none, as CI takes the Core job's; or
#                                     CC_MAC_CHECK_PREBUILT_CORES=1
#
# A run exits 0 when every step passed, 1 when one failed, 2 when none failed and one was
# skipped (a skip is not a pass), and 130 or 143 when Ctrl-C or SIGTERM ended it.
#
# A step is skipped, and the report says why, when:
#   - a step whose output it needs did not pass; the zip needs every step before it;
#   - a tool it needs is missing: Xcode 26 with Swift 6, bun 1.4.4 to build the core, jq;
#   - it opens the app, and CC for Mac or a core is running (the check never quits it), or this
#     Mac user holds CC for Mac's own data: a board paired in the Keychain, or the app's defaults.
#     Those steps run only in a Mac user that holds none, so they never meet the owner's boards,
#     keys or settings: the board they read is the stub board, as in CI;
#   - the terminal may not do what it needs: Accessibility, Automation of System Events or Screen
#     Recording, each named with where to allow it; or macOS refused a capture while it ran.
#
# What it changes it puts back, on exit, on a failure, on Ctrl-C and on SIGTERM: keyboard
# navigation (AppleKeyboardUIMode: as macOS starts, which is off, for the steps before CI turned
# it on, and on for the steps after), the Mac's appearance, the user's keychain search list, and
# the app's defaults, which the smoke scripts write. What a step left running from this
# checkout's own builds, the app, its core, the stub board or RenderScreens, it ends by pid, never
# by name. It uploads, pushes and sends nothing: the owner sends report.md.
#
# CI's App on macOS job runs each step with --step, under the step's title as its name, so the
# two lists are one: tools/mac-check/drift.test.ts fails when a step is in one and not the
# other. tools/mac-check/test.sh runs this script on Linux with stand-ins for the Mac's commands.
# The steps' functions are called by their names (step_<name>), and on_signal and on_exit by
# traps, which the linter cannot follow: SC2317 would call them unreachable, and SC2329, from
# ShellCheck 0.10, never invoked.
# shellcheck disable=SC2317,SC2329
set -uo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
CORE="$ROOT/core/dist/cc-core-darwin-arm64"
STUB="$ROOT/core/dist/stub-board-darwin-arm64"
APP="$ROOT/build/CC for Mac.app"
DOMAIN=com.commitcycle.mac
SERVICE=com.commitcycle.mac.machine-key
# A step CI gives no timeout of its own may run this long here.
DEFAULT_MINUTES=60

usage() {
  cat <<'EOF'
usage: tools/mac-check.sh [--prebuilt-cores]                run every step, into build/mac-check/
       tools/mac-check.sh --dry-run [--step <name>]         list the steps and what they run
       tools/mac-check.sh --step <name> [--prebuilt-cores]  run one step, as CI runs it
       tools/mac-check.sh --list                            name, CI timeout and title of each step
EOF
}

# The steps, in CI's order: name, CI's timeout in minutes (- for none), the steps whose output it
# needs ("every": every step before it), the tools and permissions it needs, flags, and its
# title, which is the name of its step in CI. Flags: "app", it opens the app; "capture", a
# capture macOS refused while it ran skips it.
IDS=() MINUTES=() AFTER=() TOOLS=() PERMS=() FLAGS=() TITLES=()
step() {
  IDS+=("$1") MINUTES+=("$2") AFTER+=("$3") TOOLS+=("$4") PERMS+=("$5") FLAGS+=("$6") TITLES+=("$7")
}
step toolchain - "" "arm64 xcode bun" "" "" \
  "Check Xcode 26 with Swift 6, and bun 1.4.4 when the core is built here, and show the Mac"
step cores - "" "bun" "" "" \
  "Build the core and the stub board for darwin-arm64, or take the ones already in core/dist"
step swift-tests - "cores" "xcode" "" "" \
  "Test CCCoreLink against the real core and its board reader against the stub board, pairing against both, CCStudioModel, CCTokens, and CCDesign with the vendored fonts"
step render-build - "" "xcode" "" "" \
  "Build RenderScreens, which links no core"
step render-fonts 5 "render-build" "xcode" "" "" \
  "RenderScreens draws nothing when a face of Plus Jakarta Sans does not resolve, and names the face"
step render-catalog 25 "render-build" "xcode" "screen" "" \
  "Draw every catalog entry and state, light and dark, at the minimum size and 1440x960, into screens/"
step render-compare 5 "render-catalog" "xcode jq sips screencapture" "screen" "capture" \
  "Capture the canary's live window, and draw it with cacheDisplay, beside its pictures"
step make-app - "cores" "xcode codesign iconutil" "" "" \
  "Build and sign the app"
step bundle-executables - "make-app" "" "" "" \
  "The app holds its own executable and its core, and never RenderScreens"
step bundle-fonts - "make-app" "codesign cmp" "" "" \
  "The signed app holds the four weights and their licence, and nothing else, in Resources/Fonts"
step bundle-strings - "make-app" "cmp" "" "" \
  "The signed app holds the onboarding's one strings file, as CCStudioModel's resources hold it"
step signatures - "make-app" "codesign" "" "" \
  "Show the signatures"
step restart-smoke - "make-app" "open pgrep log" "" "app" \
  "The app starts its core again when it dies, three times a minute, then says why"
step core-answers - "make-app" "" "" "" \
  "The signed core answers, and delivers every answer before it exits"
step smoke - "make-app" "open pgrep log osascript screencapture defaults" "" "app" \
  "The core starts with the app and ends with it, the menu bar shows the mark, the onboarding opens while no board is paired, a window opens and closes, and a reopen with no board opens the onboarding at step 1, and at step 2 once it was finished"
step fonts-log - "smoke" "log" "" "" \
  "The signed app registered its bundled fonts at launch"
step appearance-smoke 5 "make-app" "open pgrep log osascript defaults" "accessibility automation" "app" \
  "An appearance chosen in CC's menu applies to the open window at once and survives a restart, and System follows the Mac's setting"
step check-no-keys 5 "" "security swiftc uuidgen plutil log" "" "" \
  "tools/check-no-keys.sh names a machine key, a poll token and a stored key's value in each place it searches, and prints nothing when none is there"
step finder-icon - "make-app" "plutil open screencapture" "screen" "capture" \
  "Show what the bundle holds, and the app's icon in Finder"
step capture-menu 10 "make-app cores" "security osascript screencapture plutil codesign mkfifo open pgrep" \
  "accessibility automation screen" "app capture" \
  "Capture CC's menu, light and dark, while it loads, with counts, when the board cannot be reached, and when it is not paired any more"
step keyboard-navigation - "" "defaults" "" "" \
  "Turn on keyboard navigation for the UI tests"
step render-focus 15 "render-build keyboard-navigation" "xcode" "screen" "" \
  "Draw the Studio, its pages, the pairing view and the onboarding with keyboard focus, light and dark, into screens/focus/"
step ui-tests 25 "cores keyboard-navigation" "xcode" "" "" \
  "Test CCForMacUI's windows, keys and pictures"
step zip - "every" "ditto" "" "" \
  "Zip the app"

# What each step runs, from the repository root, with -euo pipefail. OUT is the run folder, or
# the repository root with --step, where CI's uploads read screens/, capture/ and the zip; WORK
# is a folder of the run's own, deleted at its end.

step_toolchain() {
  swift --version
  uname -m
  sw_vers
  xcodebuild -version
  if [ "$PREBUILT" = 1 ]; then
    echo "bun: not used, as the core and the stub board come from core/dist"
  else
    echo "bun $(bun --version), as core/package.json pins it"
  fi
}

step_cores() {
  if [ "$PREBUILT" = 1 ]; then
    echo "The core and the stub board come from core/dist: none is built here."
  else
    (cd core && bun install --frozen-lockfile && bun run build:darwin-arm64 && bun run build:stub:darwin-arm64)
  fi
  ls -l "$CORE" "$STUB"
  test -x "$CORE"
  test -x "$STUB"
}

step_swift_tests() {
  CC_CORE_BIN="$CORE" CC_STUB_BOARD_BIN="$STUB" \
    swift test --package-path app --skip CCForMacUITests 2>&1 | tee "$WORK/swift-test.log"
  every_run_ended "$WORK/swift-test.log"
}

step_render_build() {
  swift build --package-path app --product RenderScreens
}

step_render_fonts() {
  local bin
  bin="$(swift build --package-path app --show-bin-path)"
  mkdir -p "$WORK/no-fonts" "$WORK/no-pictures"
  if "$bin/RenderScreens" --fonts "$WORK/no-fonts" "$WORK/no-pictures" 2>"$WORK/refusal.log"; then
    echo "RenderScreens drew without the fonts." >&2
    return 1
  fi
  cat "$WORK/refusal.log"
  grep -q "PlusJakartaSans-Light does not resolve after registering the fonts in" "$WORK/refusal.log"
}

step_render_catalog() {
  echo "Renders start at $(date -u +%H:%M:%S)."
  "$(swift build --package-path app --show-bin-path)/RenderScreens" "$OUT/screens"
  echo "Renders end at $(date -u +%H:%M:%S)."
  ls -l "$OUT/screens"
}

step_render_compare() {
  tools/render/compare.sh "$(swift build --package-path app --show-bin-path)/RenderScreens" "$OUT/screens"
}

step_make_app() {
  app/scripts/make-app.sh "$CORE" "$ROOT/build"
}

step_bundle_executables() {
  ls -l "$APP/Contents/MacOS"
  test "$(names_in "$APP/Contents/MacOS")" = "CCForMac cc-core"
}

step_bundle_fonts() {
  local fonts="$APP/Contents/Resources/Fonts" expected file
  ls -l "$fonts"
  expected="OFL-PlusJakartaSans.txt PlusJakartaSans-Light.ttf PlusJakartaSans-Medium.ttf PlusJakartaSans-Regular.ttf PlusJakartaSans-SemiBold.ttf"
  test "$(names_in "$fonts")" = "$expected"
  for file in $expected; do cmp "$fonts/$file" "vendor/design-system/fonts/$file"; done
  codesign --verify --strict --verbose=2 "$APP"
}

step_bundle_strings() {
  cmp "$APP/Contents/Resources/Onboarding.strings" app/Sources/CCStudioModel/Resources/Onboarding.strings
}

step_signatures() {
  codesign --display --verbose=2 "$APP/Contents/MacOS/cc-core"
  codesign --display --verbose=2 "$APP"
}

step_restart_smoke() {
  app/scripts/restart-smoke.sh "$APP"
}

step_core_answers() {
  local core="$APP/Contents/MacOS/cc-core" answer count i
  answer=$(echo '{"id":1,"method":"hello"}' | "$core")
  echo "$answer"
  grep -q '"result":{"name":"cc-core"' <<<"$answer"
  # A reader that waits a second: the answers back up in the pipe, and the core still has to
  # deliver all of them once its stdin has closed.
  count=$(for i in $(seq 1 5000); do echo "{\"id\":$i,\"method\":\"hello\"}"; done | "$core" | {
    sleep 1
    wc -l | tr -d ' '
  })
  echo "$count of 5000 answers"
  test "$count" -eq 5000
}

step_smoke() {
  app/scripts/smoke.sh "$APP" "$OUT/capture"
}

step_fonts_log() {
  log show --last 10m --style compact --predicate 'subsystem == "com.commitcycle.mac"' | grep "fonts:" | tee "$WORK/fonts.log"
  grep -q "fonts: registered PlusJakartaSans-Light, PlusJakartaSans-Regular, PlusJakartaSans-Medium, PlusJakartaSans-SemiBold" "$WORK/fonts.log"
  if grep -q "fonts: missing" "$WORK/fonts.log"; then return 1; fi
}

step_appearance_smoke() {
  app/scripts/appearance-smoke.sh "$APP"
}

step_check_no_keys() {
  tools/check-no-keys.test.sh
}

step_finder_icon() {
  ls -l "$APP/Contents/Resources"
  plutil -extract CFBundleIconFile raw "$APP/Contents/Info.plist"
  open -R "$APP"
  sleep 3
  mkdir -p "$OUT/capture"
  screencapture -x "$OUT/capture/finder.png" || echo "macOS refused a screen capture to this process."
}

step_capture_menu() {
  CC_MAC_CHECK=1 tools/capture-menu/capture.sh "$APP" "$STUB" "$OUT/screens/menu"
}

step_keyboard_navigation() {
  defaults write -g AppleKeyboardUIMode -int 2 && defaults read -g AppleKeyboardUIMode
}

step_render_focus() {
  "$(swift build --package-path app --show-bin-path)/RenderScreens" --focus "$OUT/screens/focus"
  ls -l "$OUT/screens/focus"
}

step_ui_tests() {
  # The pairing view's, the Studio's and the onboarding's Tab tests fail, rather than skip, if
  # keyboard navigation is off. The Studio's ⌘W test checks that the real core still answers.
  CC_FULL_KEYBOARD_ACCESS=1 CC_CORE_BIN="$CORE" \
    swift test --package-path app --filter CCForMacUITests 2>&1 | tee "$WORK/ui-tests.log"
  every_run_ended "$WORK/ui-tests.log"
}

step_zip() {
  rm -f "$OUT/CC-for-Mac.zip"
  ditto -c -k --keepParent "$APP" "$OUT/CC-for-Mac.zip"
}

# A test process can exit with status 0 before its run has ended: every run that started must
# say it ended, and passed.
every_run_ended() {
  local started ended
  started=$(grep -c "Test run started" "$1" || true)
  ended=$(grep -cE "Test run with [0-9]+ tests? .*passed" "$1" || true)
  echo "Swift Testing runs started: $started; ended and passed: $ended"
  test "$started" -ge 1 && test "$started" -eq "$ended"
}

# names_in <folder>: the names in a folder, sorted, on one line.
names_in() {
  (cd "$1" && for name in *; do echo "$name"; done) | LC_ALL=C sort | xargs
}

# --- The run around the steps ---

say() { printf '%s\n' "$*"; }
warn() { printf 'mac-check: %s\n' "$*" >&2; }
minutes_of() { printf '%d:%02d' $(($1 / 60)) $(($1 % 60)); }

index_of() {
  local i
  for ((i = 0; i < ${#IDS[@]}; i++)); do
    if [ "${IDS[$i]}" = "$1" ]; then
      echo "$i"
      return 0
    fi
  done
  return 1
}
has_flag() { case " ${FLAGS[$1]} " in *" $2 "*) return 0 ;; esac; return 1; }

# bounded <seconds> <command…>: the command, ended if it runs longer, with status 124.
bounded() {
  local limit="$1" pid start
  shift
  "$@" &
  pid=$!
  start=$SECONDS
  while kill -0 "$pid" 2>/dev/null; do
    if [ $((SECONDS - start)) -ge "$limit" ]; then
      kill "$pid" 2>/dev/null
      wait "$pid" 2>/dev/null
      return 124
    fi
    sleep 0.2
  done
  wait "$pid"
}

# tree_of <pid>: the process and every process under it, parents first.
tree_of() {
  ps -A -o pid= -o ppid= 2>/dev/null | awk -v root="$1" '
    { parent[$1] = $2; order[NR] = $1 }
    END {
      keep[root] = 1
      print root
      grown = 1
      while (grown) {
        grown = 0
        for (i = 1; i <= NR; i++) {
          p = order[i]
          if (!(p in keep) && (parent[p] in keep)) { keep[p] = 1; print p; grown = 1 }
        }
      }
    }'
}

# end_pids <pid…>: TERM to each, then KILL to any still there 20 s later.
end_pids() {
  local pid left tries=0
  [ $# -gt 0 ] || return 0
  kill -TERM "$@" 2>/dev/null
  while [ "$tries" -lt 100 ]; do
    left=""
    for pid in "$@"; do
      if kill -0 "$pid" 2>/dev/null; then left="$left $pid"; fi
    done
    [ -n "$left" ] || return 0
    sleep 0.2
    tries=$((tries + 1))
  done
  # shellcheck disable=SC2086 # the pids, one word each
  kill -KILL $left 2>/dev/null
  return 0
}

# end_under_me: ends every process this script started, the running step and all under it.
end_under_me() {
  local pids
  pids="$(tree_of "$$" | sed 1d)"
  # shellcheck disable=SC2086 # the pids, one word each
  [ -z "$pids" ] || end_pids $pids
}

# The tools: why one is not there as the steps need it, in TOOL_REASON, or nothing.
xcode_reason() {
  local dir version
  if ! dir="$(xcode-select -p 2>/dev/null)"; then
    echo "Xcode 26 is not installed: install it from the App Store, open it once, then run sudo xcode-select -s /Applications/Xcode.app"
    return
  fi
  case "$dir" in
    */CommandLineTools*)
      echo "only the Command Line Tools are selected, and the steps need Xcode 26: install it, then run sudo xcode-select -s /Applications/Xcode.app"
      return
      ;;
  esac
  version="$(xcodebuild -version 2>/dev/null | sed -n 's/^Xcode \([0-9][0-9]*\).*/\1/p' | head -1)"
  if [ "$version" != 26 ]; then
    echo "the steps need Xcode 26, and xcode-select names ${version:+Xcode }${version:-an Xcode that does not answer}: install Xcode 26, then run sudo xcode-select -s with its path"
    return
  fi
  version="$(swift --version 2>/dev/null | sed -n 's/.*Swift version \([0-9][0-9]*\)\..*/\1/p' | head -1)"
  if [ "$version" != 6 ]; then
    echo "the steps need Swift 6, and swift says ${version:+Swift }${version:-nothing}: select Xcode 26 with sudo xcode-select -s"
  fi
}
bun_pin() { sed -n 's/.*"packageManager": *"bun@\([^"]*\)".*/\1/p' "$ROOT/core/package.json"; }
bun_reason() {
  local pin have
  pin="$(bun_pin)"
  if ! command -v bun >/dev/null 2>&1; then
    echo "bun $pin is not installed, or not on PATH: curl -fsSL https://bun.sh/install | bash -s bun-v$pin, then open a new terminal"
    return
  fi
  have="$(bun --version 2>/dev/null)"
  if [ "$have" != "$pin" ]; then
    echo "core/package.json pins bun $pin, and this Mac has bun ${have:-that does not answer}: curl -fsSL https://bun.sh/install | bash -s bun-v$pin"
  fi
}
tool_reason() {
  TOOL_REASON=""
  case "$1" in
    xcode)
      if [ -z "${XCODE_CHECKED:-}" ]; then
        XCODE_REASON="$(xcode_reason)"
        XCODE_CHECKED=1
      fi
      TOOL_REASON="$XCODE_REASON"
      ;;
    bun)
      [ "$PREBUILT" != 1 ] || return 0
      if [ -z "${BUN_CHECKED:-}" ]; then
        BUN_REASON="$(bun_reason)"
        BUN_CHECKED=1
      fi
      TOOL_REASON="$BUN_REASON"
      ;;
    arm64)
      local arch
      arch="$(uname -m 2>/dev/null)"
      if [ "$arch" != arm64 ]; then
        TOOL_REASON="this shell runs as ${arch:-an unknown machine}, not arm64: run the check on an Apple silicon Mac, in a terminal that does not run under Rosetta"
      fi
      ;;
    jq)
      command -v jq >/dev/null 2>&1 || TOOL_REASON="jq is missing: macOS 15 and later include it; on macOS 13 and 14, brew install jq"
      ;;
    *)
      command -v "$1" >/dev/null 2>&1 || TOOL_REASON="$1 is missing: macOS and Xcode include it"
      ;;
  esac
}

# The app's own data on this Mac. The steps that open the app run only where there is none.
domain_holds_data() {
  local text
  text="$(defaults read "$DOMAIN" 2>/dev/null)" || return 1
  [ -n "$(printf '%s' "$text" | tr -d '{}()[:space:]')" ]
}
app_reason() {
  local status=0
  APP_REASON=""
  if pgrep -x CCForMac >/dev/null 2>&1 || pgrep -x cc-core >/dev/null 2>&1; then
    APP_REASON="CC for Mac, or a core, is running: quit CC for Mac, then run the check again; the check never quits it for you"
    return
  fi
  bounded 20 security find-generic-password -s "$SERVICE" >/dev/null 2>&1 || status=$?
  case "$status" in
    0)
      APP_REASON="this Mac user has a board paired with CC for Mac (a key in the Keychain), which the app this step opens would read; the check never opens the app beside your own boards: run it from a Mac user that has never used CC for Mac (System Settings › Users & Groups)"
      return
      ;;
    44) ;;
    *)
      if [ "${GITHUB_ACTIONS:-}" != true ]; then
        APP_REASON="the Keychain did not say whether this Mac user has a board paired (security answered $status), so the step does not open the app"
        return
      fi
      ;;
  esac
  if domain_holds_data; then
    APP_REASON="this Mac user holds CC for Mac's own settings (defaults $DOMAIN), which the app this step opens would read and change: run the check from a Mac user that has never used CC for Mac (System Settings › Users & Groups); in a Mac user kept for the check, defaults delete $DOMAIN clears them"
  fi
}

# The permissions the terminal has, asked once at the start of a run: yes, no, or why unknown.
PERM_ACCESSIBILITY="not checked" PERM_SCREEN="not checked" PERM_AUTOMATION="not checked"
check_permissions() {
  local answers status=0
  tool_reason xcode
  if [ -n "$TOOL_REASON" ] || ! command -v swiftc >/dev/null 2>&1; then
    PERM_ACCESSIBILITY="not checked, for want of Xcode" PERM_SCREEN="not checked, for want of Xcode"
  else
    cat >"$WORK/permissions.swift" <<'EOF'
import ApplicationServices
import CoreGraphics

// What macOS lets this process, and so the terminal it runs in, do; asked without a prompt.
print("accessibility \(AXIsProcessTrusted() ? "yes" : "no")")
print("screen-recording \(CGPreflightScreenCaptureAccess() ? "yes" : "no")")
EOF
    if swiftc -o "$WORK/permissions" "$WORK/permissions.swift" >>"$LOGS/preflight.log" 2>&1 &&
      answers="$("$WORK/permissions" 2>>"$LOGS/preflight.log")"; then
      PERM_ACCESSIBILITY="$(printf '%s\n' "$answers" | sed -n 's/^accessibility //p')"
      PERM_SCREEN="$(printf '%s\n' "$answers" | sed -n 's/^screen-recording //p')"
    else
      PERM_ACCESSIBILITY="not checked: the check did not build (logs/preflight.log)"
      PERM_SCREEN="$PERM_ACCESSIBILITY"
    fi
  fi
  # Automation of System Events: macOS asks the first time, now rather than in a step.
  if command -v osascript >/dev/null 2>&1; then
    bounded 60 osascript -e 'tell application "System Events" to tell appearance preferences to get dark mode' \
      >"$WORK/automation.out" 2>&1 || status=$?
    cat "$WORK/automation.out" >>"$LOGS/preflight.log"
    if [ "$status" = 0 ]; then
      PERM_AUTOMATION=yes
    elif [ "$status" = 124 ]; then
      PERM_AUTOMATION="no answer within 60 s to whether the terminal may control System Events"
    elif grep -q -i -E 'not authori[sz]ed|not allowed|-1743' "$WORK/automation.out"; then
      PERM_AUTOMATION=no
    else
      PERM_AUTOMATION="not checked: osascript answered $status"
    fi
  else
    PERM_AUTOMATION="not checked, for want of osascript"
  fi
  {
    echo "Accessibility: $PERM_ACCESSIBILITY"
    echo "Screen Recording: $PERM_SCREEN"
    echo "Automation of System Events: $PERM_AUTOMATION"
  } >>"$LOGS/preflight.log"
}
perm_reason() {
  local state what where
  PERM_REASON=""
  case "$1" in
    screen)
      state="$PERM_SCREEN" what="record the screen"
      where="Screen Recording, then quit and reopen the terminal"
      ;;
    accessibility)
      state="$PERM_ACCESSIBILITY" what="use accessibility, which System Events needs to click CC's menu"
      where="Accessibility"
      ;;
    automation)
      state="$PERM_AUTOMATION" what="control System Events"
      where="Automation, System Events under the terminal"
      ;;
  esac
  case "$state" in
    yes) ;;
    no) PERM_REASON="the terminal may not $what: allow it in System Settings › Privacy & Security › $where" ;;
    *) PERM_REASON="whether the terminal may $what is unknown ($state): allow it in System Settings › Privacy & Security › $where" ;;
  esac
}

# why_skip <index>: why the step does not run, in REASON, or nothing.
why_skip() {
  local i="$1" dep j tool perm
  REASON=""
  if [ "$MODE" = run ]; then
    for dep in ${AFTER[$i]}; do
      if [ "$dep" = every ]; then
        for ((j = 0; j < i; j++)); do
          if [ "${RESULT[$j]}" != passed ]; then
            REASON="${IDS[$j]} ${RESULT[$j]}, and only a build that passed every step before this one is zipped"
            return
          fi
        done
      else
        j="$(index_of "$dep")"
        if [ "${RESULT[$j]}" != passed ]; then
          REASON="it needs what $dep makes, and $dep ${RESULT[$j]}"
          return
        fi
      fi
    done
  fi
  for tool in ${TOOLS[$i]}; do
    tool_reason "$tool"
    [ -z "$TOOL_REASON" ] || REASON="${REASON:+$REASON; }$TOOL_REASON"
  done
  [ -z "$REASON" ] || return 0
  if has_flag "$i" app; then
    app_reason
    if [ -n "$APP_REASON" ]; then
      REASON="$APP_REASON"
      return
    fi
  fi
  if [ "$MODE" = run ]; then
    for perm in ${PERMS[$i]}; do
      perm_reason "$perm"
      if [ -n "$PERM_REASON" ]; then
        REASON="$PERM_REASON"
        return
      fi
    done
  fi
}

# Settings, as found and as put back: read_default gives "<type> <value>" or "absent".
read_default() {
  local value type
  value="$(defaults read "$1" "$2" 2>/dev/null)" || {
    echo absent
    return
  }
  type="$(defaults read-type "$1" "$2" 2>/dev/null | sed -n 's/^Type is //p')"
  printf '%s %s\n' "${type:-string}" "$value"
}
write_default() {
  case "$3" in
    absent) defaults delete "$1" "$2" 2>/dev/null || true ;;
    "integer "*) defaults write "$1" "$2" -int "${3#integer }" ;;
    "float "*) defaults write "$1" "$2" -float "${3#float }" ;;
    "boolean 1" | "boolean true" | "boolean YES") defaults write "$1" "$2" -bool true ;;
    "boolean "*) defaults write "$1" "$2" -bool false ;;
    "string "*) defaults write "$1" "$2" -string "${3#string }" ;;
    *) return 1 ;;
  esac
}
shown() { case "$1" in absent) echo "not set" ;; *) echo "${1#* }" ;; esac; }
keychains() { security list-keychains -d user 2>/dev/null; }

PUT_BACK=()
remember_settings() {
  KEYBOARD_BEFORE="$(read_default -g AppleKeyboardUIMode)"
  STYLE_BEFORE="$(read_default -g AppleInterfaceStyle)"
  AUTO_BEFORE="$(read_default -g AppleInterfaceStyleSwitchesAutomatically)"
  KEYCHAINS_BEFORE="$(keychains)"
  if domain_holds_data; then DOMAIN_WAS_EMPTY=0; else DOMAIN_WAS_EMPTY=1; fi
  REMEMBERED=1
}

# keyboard_for <index>: keyboard navigation as macOS starts, which is off, before the step that
# turns it on, and on after it, as CI had it.
keyboard_for() {
  local turn now
  turn="$(index_of keyboard-navigation)"
  now="$(read_default -g AppleKeyboardUIMode)"
  if [ "$1" -lt "$turn" ] && [ "$now" != absent ]; then
    defaults delete -g AppleKeyboardUIMode
  elif [ "$1" -gt "$turn" ] && [ "$now" != "integer 2" ]; then
    defaults write -g AppleKeyboardUIMode -int 2
  fi
}

# clear_app_domain <index>: the app's defaults, which a step that opens it writes, deleted again
# when there were none before.
clear_app_domain() {
  [ "$DOMAIN_WAS_EMPTY" = 1 ] || return 0
  if defaults read "$DOMAIN" >/dev/null 2>&1; then
    defaults delete "$DOMAIN" 2>/dev/null || true
    NOTE_DOMAIN="the app's defaults ($DOMAIN), which the steps that open it write: deleted after each, as there were none before"
  fi
}

# set_dark <true|false>: the Mac's appearance, through System Events, which applies it at once.
set_dark() {
  bounded 20 osascript -e "tell application \"System Events\" to tell appearance preferences to set dark mode to $1" >/dev/null 2>&1
}

put_back_settings() {
  local now entries line
  [ -n "${REMEMBERED:-}" ] || return 0
  [ -z "${PUT_BACK_DONE:-}" ] || return 0
  PUT_BACK_DONE=1
  now="$(read_default -g AppleKeyboardUIMode)"
  if [ "$now" != "$KEYBOARD_BEFORE" ]; then
    if write_default -g AppleKeyboardUIMode "$KEYBOARD_BEFORE"; then
      PUT_BACK+=("keyboard navigation (AppleKeyboardUIMode): $(shown "$now") at the end, put back to $(shown "$KEYBOARD_BEFORE")")
    else
      PUT_BACK+=("keyboard navigation (AppleKeyboardUIMode) could not be put back to $(shown "$KEYBOARD_BEFORE"): set it in System Settings › Keyboard › Keyboard navigation")
    fi
  fi
  now="$(read_default -g AppleInterfaceStyle)"
  if [ "$now" != "$STYLE_BEFORE" ]; then
    if [ "$STYLE_BEFORE" = absent ]; then set_dark false; else set_dark true; fi
    if [ "$(read_default -g AppleInterfaceStyle)" = "$STYLE_BEFORE" ]; then
      PUT_BACK+=("the Mac's appearance (AppleInterfaceStyle): $(shown "$now") at the end, put back to $(shown "$STYLE_BEFORE")")
    elif write_default -g AppleInterfaceStyle "$STYLE_BEFORE"; then
      PUT_BACK+=("the Mac's appearance (AppleInterfaceStyle): $(shown "$now") at the end, written back as $(shown "$STYLE_BEFORE"), which System Events would not apply: choose it in System Settings › Appearance to see it now")
    else
      PUT_BACK+=("the Mac's appearance could not be put back to $(shown "$STYLE_BEFORE"): choose it in System Settings › Appearance")
    fi
  fi
  now="$(read_default -g AppleInterfaceStyleSwitchesAutomatically)"
  if [ "$now" != "$AUTO_BEFORE" ]; then
    write_default -g AppleInterfaceStyleSwitchesAutomatically "$AUTO_BEFORE" || true
    PUT_BACK+=("the Mac's automatic appearance (AppleInterfaceStyleSwitchesAutomatically): put back to $(shown "$AUTO_BEFORE")")
  fi
  if [ "$(keychains)" != "$KEYCHAINS_BEFORE" ]; then
    entries=()
    while IFS= read -r line; do
      line="${line#"${line%%[![:space:]]*}"}"
      line="${line#\"}"
      line="${line%\"}"
      [ -z "$line" ] || entries+=("$line")
    done <<<"$KEYCHAINS_BEFORE"
    if security list-keychains -d user -s ${entries[@]+"${entries[@]}"} >/dev/null 2>&1 &&
      [ "$(keychains)" = "$KEYCHAINS_BEFORE" ]; then
      PUT_BACK+=("the keychain search list: put back as it was")
    else
      PUT_BACK+=("the keychain search list could not be put back: security list-keychains -d user shows it")
    fi
  fi
  if [ "$DOMAIN_WAS_EMPTY" = 1 ] && defaults read "$DOMAIN" >/dev/null 2>&1; then
    defaults delete "$DOMAIN" 2>/dev/null || true
    NOTE_DOMAIN="the app's defaults ($DOMAIN): deleted, as there were none before"
  fi
  if [ -n "${NOTE_DOMAIN:-}" ]; then PUT_BACK+=("$NOTE_DOMAIN"); fi
}

# end_strays <index> <log>: ends what the step left running from this checkout's own builds, by
# pid: the app and its core, the cores and stub board in core/dist, RenderScreens. Never by
# name: CC for Mac installed elsewhere is not this checkout's.
STRAYS=()
end_strays() {
  local line pid command found=()
  while IFS= read -r line; do
    line="${line#"${line%%[![:space:]]*}"}"
    pid="${line%% *}"
    command="${line#* }"
    # BusyBox's ps, which the test on Linux may meet, puts the process's name in braces first.
    command="${command#\{*\} }"
    [ "$pid" != "$$" ] || continue
    case "$command" in
      "$APP/Contents/MacOS/"* | "$ROOT/core/dist/"* | "$ROOT/app/.build/"*) ;;
      *) continue ;;
    esac
    found+=("$pid")
    STRAYS+=("${IDS[$1]} left ${command%% -*} running (pid $pid): ended")
    if [ "$2" = - ]; then
      warn "${IDS[$1]} left ${command%% -*} running (pid $pid): ending it"
    else
      echo "mac-check: this step left ${command%% -*} running (pid $pid): ending it" >>"$2"
    fi
  done < <(ps -A -o pid= -o args= 2>/dev/null)
  end_pids ${found[@]+"${found[@]}"}
}

# run_step <index> <log, or - for this terminal>: runs the step, in STATUS its status, in TOOK
# its seconds, in TIMED_OUT whether it ran out of time.
STEP_PID=""
run_step() {
  local i="$1" log="$2" fn limit start
  fn="step_${IDS[$i]//-/_}"
  limit="${MINUTES[$i]}"
  [ "$limit" != - ] || limit="$DEFAULT_MINUTES"
  keyboard_for "$i"
  TIMED_OUT=""
  start=$SECONDS
  if [ "$log" = - ]; then
    (
      cd "$ROOT" || exit 1
      set -euo pipefail
      "$fn"
    ) </dev/null &
  else
    (
      cd "$ROOT" || exit 1
      set -euo pipefail
      "$fn"
    ) </dev/null >"$log" 2>&1 &
  fi
  STEP_PID=$!
  while kill -0 "$STEP_PID" 2>/dev/null; do
    if [ $((SECONDS - start)) -ge $((limit * 60)) ]; then
      TIMED_OUT=1
      # shellcheck disable=SC2046 # the pids, one word each
      end_pids $(tree_of "$STEP_PID")
      break
    fi
    sleep 0.2
  done
  wait "$STEP_PID" 2>/dev/null
  STATUS=$?
  STEP_PID=""
  TOOK=$((SECONDS - start))
  end_strays "$i" "$log"
  if has_flag "$i" app; then clear_app_domain; fi
}

# refusal_in <log>: the first line in which macOS refused the step a capture or a permission.
refusal_in() { grep -m1 'macOS refused' "$1" 2>/dev/null | cut -c1-300; }
where_to_allow() {
  case "$1" in
    *[Ss]creen*) echo "System Settings › Privacy & Security › Screen Recording" ;;
    *Keychain*) echo "the Keychain, which kept the stub's key from the app" ;;
    *) echo "System Settings › Privacy & Security › Accessibility and Automation" ;;
  esac
}

INTERRUPTED=""
on_signal() {
  INTERRUPTED="$1"
  if [ -n "$STEP_PID" ]; then warn "SIG$1: ending ${CURRENT:-the step} and putting back what it changed"; fi
  end_under_me
}

# wrap_up: ends whatever still runs, and puts back what the steps changed; once.
wrap_up() {
  local line
  [ -z "${WRAPPED:-}" ] || return 0
  WRAPPED=1
  trap '' INT TERM
  end_under_me
  put_back_settings
  if [ "$MODE" = step ] && [ "${#PUT_BACK[@]}" -gt 0 ]; then
    for line in "${PUT_BACK[@]}"; do warn "put back: $line"; done
  fi
}
on_exit() {
  wrap_up
  [ -z "${WORK:-}" ] || rm -rf "$WORK"
}

# tidy <file>: the report as it may leave the Mac: the home folder as ~, and the shape of a
# machine key or a poll token left out, should a log have held one.
tidy() {
  local text tilde='~' home="${HOME:-}"
  text="$(cat "$1")"
  home="${home%/}"
  # bash 3.2, macOS's own, takes a pattern in quotes only as a plain variable.
  if [ -n "$home" ]; then text="${text//"$home"/$tilde}"; fi
  printf '%s\n' "$text" | sed -E -e 's/ccm_[0-9A-Fa-f]{32}/ccm_<left out>/g' -e 's/pair_[0-9A-Fa-f]{32}/pair_<left out>/g'
}
cell() {
  local text="$1"
  printf '%s' "${text//|/\\|}"
}

write_report() {
  local i result reason line passed=0 failed=0 skipped=0 draft="$WORK/report.md"
  for ((i = 0; i < ${#IDS[@]}; i++)); do
    case "${RESULT[$i]}" in
      passed) passed=$((passed + 1)) ;;
      failed) failed=$((failed + 1)) ;;
      *) skipped=$((skipped + 1)) ;;
    esac
  done
  if [ -n "$INTERRUPTED" ]; then
    EXIT=$((128 + $([ "$INTERRUPTED" = INT ] && echo 2 || echo 15)))
  elif [ "$failed" -gt 0 ]; then
    EXIT=1
  elif [ "$skipped" -gt 0 ]; then
    EXIT=2
  else
    EXIT=0
  fi
  SUMMARY="mac-check $SHORT · macOS $MACOS_VERSION · $XCODE_SHORT · $passed passed, $failed failed, $skipped skipped · exit $EXIT"
  {
    echo "# The Mac check"
    echo
    echo "\`$SUMMARY\`"
    echo
    echo "- Commit: $COMMIT on $BRANCH$DIRTY"
    echo "- Started: $STARTED, and took $(minutes_of $((SECONDS - RUN_START)))"
    echo "- Mac: macOS $MACOS_VERSION ($MACOS_BUILD), $ARCH"
    echo "- Xcode: $XCODE_LINE"
    echo "- Swift: $SWIFT_LINE"
    echo "- bun: $BUN_LINE"
    echo "- The terminal may use Accessibility: $PERM_ACCESSIBILITY; record the screen: $PERM_SCREEN; control System Events: $PERM_AUTOMATION"
    case "$EXIT" in
      0) echo "- Exit code 0: every step passed." ;;
      1) echo "- Exit code 1: $failed failed." ;;
      2) echo "- Exit code 2: none failed, and $skipped skipped; a skip is not a pass." ;;
      *) echo "- Exit code $EXIT: SIG$INTERRUPTED ended the run." ;;
    esac
    echo
    echo "| # | Step | Result | Time | Why skipped, or what to know |"
    echo "|---:|---|---|---:|---|"
    for ((i = 0; i < ${#IDS[@]}; i++)); do
      result="${RESULT[$i]:-skipped}"
      reason="${NOTE[$i]}"
      echo "| $((i + 1)) | \`${IDS[$i]}\`: $(cell "${TITLES[$i]}") | $result | ${SECS[$i]:-—} | $(cell "$reason") |"
    done
    if [ "${#PUT_BACK[@]}" -gt 0 ]; then
      echo
      echo "## Put back"
      echo
      for line in "${PUT_BACK[@]}"; do echo "- $line"; done
    fi
    if [ "${#STRAYS[@]}" -gt 0 ]; then
      echo
      echo "## Left running, and ended by pid"
      echo
      for line in "${STRAYS[@]}"; do echo "- $line"; done
    fi
    for ((i = 0; i < ${#IDS[@]}; i++)); do
      [ "${RESULT[$i]}" = failed ] || continue
      echo
      echo "## \`${IDS[$i]}\` failed"
      echo
      echo "The last 40 lines of logs/${IDS[$i]}.log:"
      echo
      echo '````text'
      tail -n 40 "$LOGS/${IDS[$i]}.log" 2>/dev/null
      echo '````'
    done
  } >"$draft"
  tidy "$draft" >"$RUN/report.md"
}

# --- Arguments ---

MODE=run ONLY="" DRY="" PREBUILT=0
case "${CC_MAC_CHECK_PREBUILT_CORES:-}" in 1 | true | yes) PREBUILT=1 ;; esac
while [ $# -gt 0 ]; do
  case "$1" in
    --dry-run) DRY=1 ;;
    --list) MODE=list ;;
    --step)
      if [ $# -lt 2 ]; then
        usage >&2
        exit 64
      fi
      MODE=step ONLY="$2"
      shift
      ;;
    --prebuilt-cores) PREBUILT=1 ;;
    -h | --help)
      usage
      exit 0
      ;;
    *)
      warn "no such argument: $1"
      usage >&2
      exit 64
      ;;
  esac
  shift
done
if [ -n "$ONLY" ] && ! index_of "$ONLY" >/dev/null; then
  warn "no step is named $ONLY; the steps: ${IDS[*]}"
  exit 64
fi

if [ "$MODE" = list ]; then
  for ((i = 0; i < ${#IDS[@]}; i++)); do printf '%s\t%s\t%s\n' "${IDS[$i]}" "${MINUTES[$i]}" "${TITLES[$i]}"; done
  exit 0
fi

if [ -n "$DRY" ]; then
  turn="$(index_of keyboard-navigation)"
  say "tools/mac-check.sh --dry-run: what a run does, in order. Nothing runs."
  say
  say "A run writes build/mac-check/<short sha>-<UTC time>/: report.md, logs/<step>.log, screens/,"
  say "capture/ and CC-for-Mac.zip. Each step runs from the repository root with -euo pipefail, where"
  say "  ROOT=$ROOT"
  say "  OUT=\$ROOT/build/mac-check/<short sha>-<UTC time>, or \$ROOT with --step"
  say "  CORE=$CORE"
  say "  STUB=$STUB"
  say "  APP=$APP"
  say "  WORK=a folder of the run's own, deleted at its end"
  if [ "$PREBUILT" = 1 ]; then
    say "  PREBUILT=1: the core and the stub board come from core/dist, and none is built"
  else
    say "  PREBUILT=0: the core and the stub board are built here, with bun"
  fi
  for ((i = 0; i < ${#IDS[@]}; i++)); do
    [ -z "$ONLY" ] || [ "$ONLY" = "${IDS[$i]}" ] || continue
    if [ "$i" -lt "$turn" ]; then keyboard="off, as macOS starts"; elif [ "$i" -gt "$turn" ]; then keyboard=on; else keyboard="turned on here"; fi
    say
    say "$((i + 1)). ${IDS[$i]}: ${TITLES[$i]}"
    say "   after: ${AFTER[$i]:-nothing} · tools: ${TOOLS[$i]:-none} · permissions: ${PERMS[$i]:-none} · keyboard navigation: $keyboard"
    [ "${MINUTES[$i]}" = - ] || say "   timeout: ${MINUTES[$i]} minutes, as in CI"
    if has_flag "$i" app; then say "   opens the app: only in a Mac user with no board paired and no CC for Mac defaults, and CC for Mac not running"; fi
    if has_flag "$i" capture; then say "   skipped, not passed, when macOS refuses its capture"; fi
    declare -f "step_${IDS[$i]//-/_}" | sed -e '1,2d' -e '$d' -e 's/^/   /'
  done
  exit 0
fi

# --- A step, or a run ---

cd "$ROOT" || exit 1
WORK="$(mktemp -d)"
trap on_exit EXIT
trap 'on_signal INT' INT
trap 'on_signal TERM' TERM
remember_settings

RESULT=() NOTE=() SECS=()
for ((i = 0; i < ${#IDS[@]}; i++)); do RESULT+=("") NOTE+=("") SECS+=(""); done

if [ "$MODE" = step ]; then
  i="$(index_of "$ONLY")"
  CURRENT="$ONLY"
  OUT="$ROOT"
  why_skip "$i"
  if [ -n "$REASON" ]; then
    warn "$ONLY is skipped: $REASON"
    exit 2
  fi
  run_step "$i" -
  if [ -n "$TIMED_OUT" ]; then warn "$ONLY ran out of time after ${MINUTES[$i]} minutes"; fi
  if [ -n "$INTERRUPTED" ]; then
    [ "$INTERRUPTED" = INT ] && exit 130
    exit 143
  fi
  exit "$STATUS"
fi

RUN_START=$SECONDS
STARTED="$(date -u '+%Y-%m-%d %H:%M:%S UTC')"
COMMIT="$(git rev-parse HEAD 2>/dev/null || echo "not a git checkout")"
SHORT="$(git rev-parse --short HEAD 2>/dev/null || echo nogit)"
BRANCH="$(git rev-parse --abbrev-ref HEAD 2>/dev/null || echo "no branch")"
DIRTY=""
if [ -n "$(git status --porcelain 2>/dev/null | head -1)" ]; then DIRTY=", with changes not committed"; fi
RUN="build/mac-check/$SHORT-$(date -u +%Y%m%dT%H%M%SZ)"
OUT="$ROOT/$RUN"
LOGS="$OUT/logs"
mkdir -p "$LOGS"

MACOS_VERSION="$(sw_vers -productVersion 2>/dev/null || echo unknown)"
MACOS_BUILD="$(sw_vers -buildVersion 2>/dev/null || echo "build unknown")"
ARCH="$(uname -m 2>/dev/null || echo unknown)"
tool_reason xcode
if [ -z "$TOOL_REASON" ]; then
  XCODE_LINE="$(xcodebuild -version 2>/dev/null | tr '\n' ' ' | sed 's/ *$//')"
  XCODE_SHORT="$(xcodebuild -version 2>/dev/null | head -1)"
  SWIFT_LINE="$(swift --version 2>/dev/null | grep -m1 'Swift version' || echo unknown)"
else
  XCODE_LINE="missing: $TOOL_REASON" XCODE_SHORT="no Xcode 26" SWIFT_LINE="missing, with Xcode"
fi
if [ "$PREBUILT" = 1 ]; then
  BUN_LINE="not used: the core and the stub board came from core/dist"
elif command -v bun >/dev/null 2>&1; then
  BUN_LINE="$(bun --version 2>/dev/null || echo "does not answer"), and core/package.json pins $(bun_pin)"
else
  BUN_LINE="missing; core/package.json pins $(bun_pin)"
fi

say "CC for Mac: the Mac check, at $SHORT$DIRTY, into $RUN"
say "Asking what macOS lets the terminal do. If macOS asks whether the terminal may control System Events, choose OK."
check_permissions
say "  Accessibility: $PERM_ACCESSIBILITY · Screen Recording: $PERM_SCREEN · Automation of System Events: $PERM_AUTOMATION"

count=${#IDS[@]}
for ((i = 0; i < count; i++)); do
  id="${IDS[$i]}"
  CURRENT="$id"
  label="$(printf '[%2d/%d] %-20s' $((i + 1)) "$count" "$id")"
  if [ -n "$INTERRUPTED" ]; then
    RESULT[i]=skipped NOTE[i]="SIG$INTERRUPTED ended the run before this step"
    continue
  fi
  why_skip "$i"
  if [ -n "$REASON" ]; then
    RESULT[i]=skipped NOTE[i]="$REASON"
    say "$label skipped: $REASON"
    continue
  fi
  printf '%s ' "$label"
  run_step "$i" "$LOGS/$id.log"
  SECS[i]="$(minutes_of "$TOOK")"
  refusal="$(refusal_in "$LOGS/$id.log")"
  if [ -n "$INTERRUPTED" ]; then
    RESULT[i]=failed NOTE[i]="SIG$INTERRUPTED ended it"
  elif [ -n "$TIMED_OUT" ]; then
    RESULT[i]=failed NOTE[i]="it ran out of time after ${MINUTES[$i]/-/$DEFAULT_MINUTES} minutes"
  elif [ "$STATUS" != 0 ]; then
    RESULT[i]=failed NOTE[i]="it answered $STATUS: the end of logs/$id.log is below"
  elif [ -n "$refusal" ] && has_flag "$i" capture; then
    RESULT[i]=skipped NOTE[i]="$refusal: allow it in $(where_to_allow "$refusal")"
  else
    RESULT[i]=passed
    if [ -n "$refusal" ]; then NOTE[i]="its checks passed, and $refusal"; fi
  fi
  say "${RESULT[$i]} (${SECS[$i]})${NOTE[$i]:+: ${NOTE[$i]}}"
done

wrap_up
write_report
say
say "The run folder: $OUT"
say "Send back $OUT/report.md, and this line:"
say "$SUMMARY"
exit "$EXIT"
