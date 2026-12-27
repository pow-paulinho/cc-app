#!/usr/bin/env bash
# The Mac check in one command (CC-22). There is no CI: a merge goes in on the Linux checks,
# and the owner runs this on their Mac afterwards. It runs what CI's App on macOS job ran, in
# the same order, a step at a time, and writes one folder a run:
#
#   build/mac-check/<short sha>-<UTC time>/
#     report.md        what to send back: the commit, macOS, Xcode and bun; each step's result,
#                      passed, failed or skipped and why, and its time; the last 40 lines of each
#                      failed step's log. Nothing secret, and the home folder only as ~.
#     logs/<step>.log  each step's whole output, with the shape of a key left out; preflight.log,
#                      what macOS lets the terminal do and the settings as the run found them
#     screens/         the pictures, as CI's screens artifact held them: the catalog, the canary's
#                      live captures, menu/ (whole-screen) and focus/
#     capture/         the smoke test's whole-screen captures and the Finder's, as CI's
#                      menu-bar-capture artifact held them
#     CC-for-Mac.zip   the app, zipped only when every step before it passed
#
# From the repository root, in a Mac user of its own, an Administrator, with the Mac left alone
# while it runs:
#
#   tools/mac-check.sh --app-steps    every step, in order
#   tools/mac-check.sh                every step but the five that drive the desktop
#   tools/mac-check.sh --dry-run      every step, in order, with what it runs; nothing runs
#   tools/mac-check.sh --step <name>  one step, as CI's job runs it, its output here and no
#                                     report; it answers with the step's status, 2 when skipped.
#                                     It writes at the repository root, and runs whether or not
#                                     the steps before it passed
#   tools/mac-check.sh --list         a step a line: its name, CI's timeout in minutes or -, its title
#   --app-steps                       run the steps that open CC for Mac or the Finder, send keys
#                                     through System Events, change dark mode and take whole-screen
#                                     pictures; or CC_MAC_CHECK_DEDICATED_USER=1, as CI sets it
#   --prebuilt-cores                  take the core, cc-hook and the stub board already in core/dist
#                                     and build none, as CI takes the Core job's; or
#                                     CC_MAC_CHECK_PREBUILT_CORES=1
#
# A run exits 0 when every step passed, 1 when one failed, 2 when none failed and one was
# skipped (a skip is not a pass), 129, 130 or 143 when SIGHUP (the terminal closed), Ctrl-C or
# SIGTERM ended it, 64 on a usage error, and 75 when another run of it holds
# build/mac-check/.lock. A full run keeps the Mac awake with caffeinate while it runs.
#
# A step is skipped, and the report says why, when:
#   - this shell is not arm64 (Rosetta), for every step;
#   - a step whose output it needs did not pass; the zip needs every step before it;
#   - it drives the desktop, and the run was not given --app-steps;
#   - a tool it needs is missing: Xcode 26 or 27 with Swift 6, bun 1.4.4 to build the core and to
#     fetch herdr-core, jq; or it
#     reads the unified log, which takes an Administrator;
#   - it opens the app, and CC for Mac or a core is running in any Mac user (the check never quits
#     it), or this Mac user holds CC for Mac's own data: a board paired in the Keychain, or the
#     app's defaults. Those steps run only in a Mac user that holds none, so they never meet the
#     owner's boards, keys or settings: the board they read is the stub board, as in CI;
#   - the terminal may not do what it needs: Accessibility, Automation of System Events or Screen
#     Recording, each named with where to allow it; or macOS refused a capture while it ran.
#
# What it changes it puts back, on exit, on a failure, on Ctrl-C, SIGTERM and SIGHUP: keyboard
# navigation (AppleKeyboardUIMode: as macOS starts, which is off, for the steps before CI turned
# it on, and on for the steps after), the Mac's appearance, the run's own keychains in the user's
# keychain search list, and the app's defaults, which the steps that open it write. A full run
# prints the settings as it found them first, into logs/preflight.log too, to put back by hand
# should the run be killed. What a step started from this checkout's own builds and left
# running, the app, its core, the stub board or RenderScreens, it ends by pid: only this Mac
# user's processes that were not there before the step. It uploads, pushes and sends nothing:
# the owner sends report.md.
#
# CI's App on macOS job runs each step with --step, under the step's title as its name, so the
# two lists are one: tools/mac-check/drift.test.ts fails when a step is in one and not the
# other. tools/mac-check/test.sh runs this script on Linux with stand-ins for the Mac's commands.
# The steps' functions are called by their names (step_<name>), and on_signal and on_exit by
# traps, which the linter cannot follow: SC2317 would call them unreachable, and SC2329, from
# ShellCheck 0.10, never invoked.
# shellcheck disable=SC2317,SC2329
set -uo pipefail

# The physical path: macOS starts the app by it, and /tmp, for one, is a link to /private/tmp.
ROOT="$(cd "$(dirname "$0")/.." && pwd -P)"
CORE="$ROOT/core/dist/cc-core-darwin-arm64"
# cc-hook, which bun builds beside the core (CC-52).
HOOK="$ROOT/core/dist/cc-hook-darwin-arm64"
STUB="$ROOT/core/dist/stub-board-darwin-arm64"
APP="$ROOT/build/CC for Mac.app"
DOMAIN=com.commitcycle.mac
SERVICE=com.commitcycle.mac.machine-key
# A step CI gives no timeout of its own may run this long here.
DEFAULT_MINUTES=60

usage() {
  cat <<'EOF'
usage: tools/mac-check.sh [--app-steps] [--prebuilt-cores]                run every step, into build/mac-check/
       tools/mac-check.sh --dry-run [--step <name>]                       list the steps and what they run
       tools/mac-check.sh --step <name> [--app-steps] [--prebuilt-cores]  run one step, as CI runs it
       tools/mac-check.sh --list                                          name, CI timeout and title of each step
EOF
}

# The steps, in CI's order: name, CI's timeout in minutes (- for none), the steps whose output it
# needs ("every": every step before it), the tools and permissions it needs, flags, and its
# title, which is the name of its step in CI. Tools: commands, or "xcode", "bun", "bun-fetch" (bun,
# even with --prebuilt-cores: herdr-core's fetch runs on it), "jq", "admin"
# (it reads the unified log) and "keychains" (the user's search list could be read). Flags: "app",
# it opens the app; "desktop", it drives the desktop and runs only with --app-steps; "capture", a
# capture macOS refused while it ran skips it. Every step needs an arm64 shell.
IDS=() MINUTES=() AFTER=() TOOLS=() PERMS=() FLAGS=() TITLES=()
step() {
  IDS+=("$1") MINUTES+=("$2") AFTER+=("$3") TOOLS+=("$4") PERMS+=("$5") FLAGS+=("$6") TITLES+=("$7")
}
step toolchain - "" "xcode bun" "" "" \
  "Check Xcode 26 or 27 with Swift 6, and bun 1.4.4 when the core is built here, and show the Mac"
step cores - "" "bun" "" "" \
  "Build the core, cc-hook and the stub board for darwin-arm64, or take the ones already in core/dist"
step herdr-core - "" "bun-fetch" "" "" \
  "Fetch herdr-core 0.1.23 for macOS on Apple silicon, and refuse it unless it matches CC-8's pins"
step swift-tests - "cores" "xcode" "" "" \
  "Test CCCoreLink against the real core and its board reader against the stub board, pairing and notifications against both, the reader's budget with notifications on, CCStudioModel, CCTokens, and CCDesign with the vendored fonts"
step render-build - "" "xcode" "" "" \
  "Build RenderScreens, which links no core"
step render-fonts 5 "render-build" "xcode" "" "" \
  "RenderScreens draws nothing when a face of Plus Jakarta Sans does not resolve, and names the face"
# 45 minutes: it took 23:08 at 958ac7f and ran past 25 at fd8d08f, with the Island's states without a
# notch added (CC-81), and each page the board's parity tasks add draws more.
step render-catalog 45 "render-build" "xcode" "screen" "" \
  "Draw every catalog entry and state, light and dark, at the minimum size and 1440x960, into screens/"
step render-compare 5 "render-catalog" "xcode jq sips screencapture" "screen" "capture" \
  "Capture the canary's live window, and draw it with cacheDisplay, beside its pictures"
step make-app - "cores herdr-core" "xcode codesign iconutil" "" "" \
  "Build and sign the app"
step bundle-executables - "make-app" "otool" "" "" \
  "The app holds its own executable, its core, cc-hook and herdr-core, and never RenderScreens; neither the core nor cc-hook is stripped"
step bundle-fonts - "make-app" "codesign cmp" "" "" \
  "The signed app holds the four weights and their licence, and nothing else, in Resources/Fonts"
step bundle-strings - "make-app" "cmp" "" "" \
  "The signed app holds the onboarding's one strings file, as CCStudioModel's resources hold it"
step signatures - "make-app" "codesign" "" "" \
  "Show the signatures, from the inside out, and herdr-core carries none of Herdr's entitlements"
step restart-smoke - "make-app" "open pgrep log admin" "" "app desktop" \
  "The app starts its core again when it dies, three times a minute, then says why"
step core-answers - "make-app" "" "" "" \
  "The signed core answers, and delivers every answer before it exits"
step smoke - "make-app" "open pgrep log admin osascript screencapture defaults" "automation" "app desktop" \
  "The core starts with the app and ends with it, the menu bar shows the mark, the onboarding opens while no board is paired, a window opens and closes, and a reopen with no board opens the onboarding at step 1, and at step 2 once it was finished"
step fonts-log - "smoke" "log admin" "" "" \
  "The signed app registered its bundled fonts at launch"
step appearance-smoke 5 "make-app" "open pgrep log admin osascript defaults" "accessibility automation" "app desktop" \
  "An appearance chosen in CC's menu applies to the open window at once and survives a restart, and System follows the Mac's setting"
step check-no-keys 5 "" "security swiftc uuidgen plutil log admin" "" "" \
  "tools/check-no-keys.sh names a machine key, a poll token and a stored key's value in each place it searches, and prints nothing when none is there"
step finder-icon - "make-app" "plutil open screencapture" "screen" "desktop capture" \
  "Show what the bundle holds, and the app's icon in Finder"
step capture-menu 10 "make-app cores" "security keychains osascript screencapture plutil codesign mkfifo open pgrep log admin" \
  "accessibility automation screen" "app desktop capture" \
  "Capture CC's menu, light and dark, while it loads, with counts, when the board cannot be reached, and when it is not paired any more"
step keyboard-navigation - "" "defaults" "" "" \
  "Turn on keyboard navigation for the UI tests"
step render-focus 15 "render-build keyboard-navigation" "xcode" "screen" "" \
  "Draw the Studio, its pages, the pairing view, the onboarding and the Notifications window with keyboard focus, light and dark, into screens/focus/"
step ui-tests 60 "cores keyboard-navigation" "xcode" "" "" \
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
    echo "bun $(bun --version 2>/dev/null || echo missing): herdr-core's fetch runs on it, and the core, cc-hook and the stub board come from core/dist"
  else
    echo "bun $(bun --version), as core/package.json pins it"
  fi
}

step_cores() {
  if [ "$PREBUILT" = 1 ]; then
    echo "The core, cc-hook and the stub board come from core/dist: none is built here."
  else
    (cd core && bun install --frozen-lockfile && bun run build:darwin-arm64 && bun run build:stub:darwin-arm64)
  fi
  ls -l "$CORE" "$HOOK" "$STUB"
  test -x "$CORE"
  test -x "$HOOK"
  test -x "$STUB"
}

step_herdr_core() {
  # Into build/herdr-core/cache/, where make-app.sh takes it, checking it against the pins again.
  bun tools/herdr-core/fetch.ts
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
  local name
  ls -l "$APP/Contents/MacOS"
  test "$(names_in "$APP/Contents/MacOS")" = "CCForMac cc-core cc-hook herdr-core"
  # bun keeps the program in a segment of its own, __BUN, which strip would take out.
  for name in cc-core cc-hook; do
    if ! otool -l "$APP/Contents/MacOS/$name" | grep -q "segname __BUN"; then
      echo "$name has no __BUN segment: it was stripped" >&2
      return 1
    fi
    echo "$name keeps its __BUN segment"
  done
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
  local entitlements
  codesign --display --verbose=2 "$APP/Contents/MacOS/herdr-core"
  codesign --display --verbose=2 "$APP/Contents/MacOS/cc-hook"
  codesign --display --verbose=2 "$APP/Contents/MacOS/cc-core"
  codesign --display --verbose=2 "$APP"
  entitlements="$(codesign --display --entitlements - "$APP/Contents/MacOS/herdr-core" 2>/dev/null)"
  if [ -n "$entitlements" ]; then
    printf 'herdr-core carries entitlements:\n%s\n' "$entitlements" >&2
    return 1
  fi
  echo "herdr-core carries no entitlements"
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
  local pid left still tries=0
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
  # Gone within 2 s, so that what comes next does not see them.
  tries=0
  while [ "$tries" -lt 10 ]; do
    still=""
    for pid in $left; do
      if kill -0 "$pid" 2>/dev/null; then still="$still $pid"; fi
    done
    [ -n "$still" ] || return 0
    left="$still"
    sleep 0.2
    tries=$((tries + 1))
  done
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
# Xcode 26 or 27: the steps were run with 26 in CI, and the owner's Mac compiled them with 27.3
# (CC-26). Another major version is refused until someone has run the steps with it on a Mac.
xcode_reason() {
  local dir version
  if ! dir="$(xcode-select -p 2>/dev/null)"; then
    echo "Xcode 26 or 27 is not installed: install it from the App Store, open it once, then run sudo xcode-select -s /Applications/Xcode.app"
    return
  fi
  case "$dir" in
    */CommandLineTools*)
      echo "only the Command Line Tools are selected, and the steps need Xcode 26 or 27: install one, then run sudo xcode-select -s /Applications/Xcode.app"
      return
      ;;
  esac
  version="$(xcodebuild -version 2>/dev/null | sed -n 's/^Xcode \([0-9][0-9]*\).*/\1/p' | head -1)"
  case "$version" in
    26 | 27) ;;
    *)
      echo "the steps need Xcode 26 or 27, and xcode-select names ${version:+Xcode }${version:-an Xcode that does not answer}: install Xcode 26 or 27, then run sudo xcode-select -s with its path"
      return
      ;;
  esac
  version="$(swift --version 2>/dev/null | sed -n 's/.*Swift version \([0-9][0-9]*\)\..*/\1/p' | head -1)"
  if [ "$version" != 6 ]; then
    echo "the steps need Swift 6, and swift says ${version:+Swift }${version:-nothing}: select Xcode 26 or 27 with sudo xcode-select -s"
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
    bun | bun-fetch)
      # The core needs bun only when it is built here; herdr-core's fetch needs it either way.
      [ "$PREBUILT" != 1 ] || [ "$1" = bun-fetch ] || return 0
      if [ -z "${BUN_CHECKED:-}" ]; then
        BUN_REASON="$(bun_reason)"
        BUN_CHECKED=1
      fi
      TOOL_REASON="$BUN_REASON"
      ;;
    arm64)
      if [ -z "${ARM64_CHECKED:-}" ]; then
        local arch
        arch="$(uname -m 2>/dev/null)"
        ARM64_REASON=""
        if [ "$arch" != arm64 ]; then
          ARM64_REASON="this shell runs as ${arch:-an unknown machine}, not arm64: run the check on an Apple silicon Mac, in a terminal that does not run under Rosetta"
        fi
        ARM64_CHECKED=1
      fi
      TOOL_REASON="$ARM64_REASON"
      ;;
    admin)
      if [ -z "${ADMIN_CHECKED:-}" ]; then
        ADMIN_REASON=""
        case " $(id -Gn 2>/dev/null) " in
          *" admin "*) ;;
          *) ADMIN_REASON="it reads the unified log (log show), which takes an Administrator, and this Mac user is not one: run the check from a Mac user that is (System Settings › Users & Groups)" ;;
        esac
        ADMIN_CHECKED=1
      fi
      TOOL_REASON="$ADMIN_REASON"
      ;;
    keychains)
      if [ "$KEYCHAINS_READ" != 1 ]; then
        TOOL_REASON="security listed no keychain in this Mac user's search list at the start, and capture.sh would leave the list holding its own alone: security list-keychains -d user shows the list"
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
# running_here <name>: whether a process of that name runs in this Mac user.
running_here() { pgrep -U "$(id -u)" -x "$1" >/dev/null 2>&1; }
# running_elsewhere <name>: the Mac user another process of that name runs in, if one does.
running_elsewhere() {
  local pid user
  for pid in $(pgrep -x "$1" 2>/dev/null); do
    if ! pgrep -U "$(id -u)" -x "$1" 2>/dev/null | grep -qx "$pid"; then
      user="$(ps -o user= -p "$pid" 2>/dev/null | tr -d ' ')"
      echo "${user:-a Mac user ps did not name}"
      return 0
    fi
  done
  return 1
}
app_reason() {
  local status=0 name user
  APP_REASON=""
  for name in CCForMac cc-core; do
    if running_here "$name"; then
      APP_REASON="CC for Mac, or a core ($name), is running in this Mac user: quit CC for Mac, then run the check again; the check never quits it for you"
      return
    fi
  done
  for name in CCForMac cc-core; do
    if user="$(running_elsewhere "$name")"; then
      APP_REASON="CC for Mac, or a core ($name), is running in another Mac user, $user, and the smoke scripts count every Mac user's processes: quit CC for Mac there, or log that user out, then run the check again"
      return
    fi
  done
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
DESKTOP_REASON="it drives the desktop: it opens CC for Mac or the Finder, sends keys and clicks through System Events, changes dark mode or takes whole-screen pictures. It runs only with --app-steps (or CC_MAC_CHECK_DEDICATED_USER=1), in a Mac user of its own, an Administrator, with the Mac left alone"
why_skip() {
  local i="$1" dep j tool perm
  REASON=""
  tool_reason arm64
  if [ -n "$TOOL_REASON" ]; then
    REASON="$TOOL_REASON"
    return
  fi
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
  if has_flag "$i" desktop && [ "$APP_STEPS" != 1 ]; then
    REASON="$DESKTOP_REASON"
    return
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
is_dark() { [ "$1" = "string Dark" ]; }
appearance_of() { if is_dark "$1"; then echo dark; else echo light; fi; }

# keychain_list: the user's keychain search list, a path a line; it fails when security does.
keychain_list() {
  local text line
  text="$(security list-keychains -d user 2>/dev/null)" || return 1
  while IFS= read -r line; do
    line="${line#"${line%%[![:space:]]*}"}"
    line="${line#\"}"
    line="${line%\"}"
    [ -z "$line" ] || printf '%s\n' "$line"
  done <<<"$text"
}
# The keychains the steps make in folders of their own, and delete: capture.sh's and
# check-no-keys.test.sh's. Only these leave the search list at the end, and only when the run
# put them there.
RUN_KEYCHAINS="capture-menu.keychain-db check-no-keys.keychain-db"

PUT_BACK=()
KEYCHAINS_READ=0
remember_settings() {
  KEYBOARD_BEFORE="$(read_default -g AppleKeyboardUIMode)"
  STYLE_BEFORE="$(read_default -g AppleInterfaceStyle)"
  AUTO_BEFORE="$(read_default -g AppleInterfaceStyleSwitchesAutomatically)"
  KEYCHAINS_READ=0
  if KEYCHAINS_BEFORE="$(keychain_list)" && [ -n "$KEYCHAINS_BEFORE" ]; then KEYCHAINS_READ=1; fi
  if domain_holds_data; then DOMAIN_WAS_EMPTY=0; else DOMAIN_WAS_EMPTY=1; fi
  APP_STEP_RAN=""
  REMEMBERED=1
}

# settings_before: the settings as the run found them, and how to put each back by hand, should
# the run be killed before it can.
settings_before() {
  local entry list=""
  echo "The settings this run may change, as it found them, and how to put each back by hand should it be killed:"
  case "$KEYBOARD_BEFORE" in
    absent) echo "  keyboard navigation (AppleKeyboardUIMode): not set; defaults delete -g AppleKeyboardUIMode" ;;
    "integer "*) echo "  keyboard navigation (AppleKeyboardUIMode): ${KEYBOARD_BEFORE#integer }; defaults write -g AppleKeyboardUIMode -int ${KEYBOARD_BEFORE#integer }" ;;
    *) echo "  keyboard navigation (AppleKeyboardUIMode): $(shown "$KEYBOARD_BEFORE"); System Settings › Keyboard › Keyboard navigation" ;;
  esac
  echo "  the Mac's appearance: $(appearance_of "$STYLE_BEFORE"); System Settings › Appearance"
  if [ "$AUTO_BEFORE" = "boolean 1" ]; then
    echo "  automatic appearance (AppleInterfaceStyleSwitchesAutomatically): on; choose Auto in System Settings › Appearance"
  else
    echo "  automatic appearance (AppleInterfaceStyleSwitchesAutomatically): $(shown "$AUTO_BEFORE")"
  fi
  if [ "$KEYCHAINS_READ" = 1 ]; then
    while IFS= read -r entry; do list="$list \"$entry\""; done <<<"$KEYCHAINS_BEFORE"
    echo "  the keychain search list:$list; security list-keychains -d user -s$list"
  else
    echo "  the keychain search list: security listed none, so the run leaves it as it is"
  fi
  if [ "$DOMAIN_WAS_EMPTY" = 1 ]; then
    echo "  CC for Mac's defaults ($DOMAIN): none; defaults delete $DOMAIN"
  else
    echo "  CC for Mac's defaults ($DOMAIN): some, so no step opens the app"
  fi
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

# clear_app_domain: the app's defaults, which the steps that open it write, deleted when there
# were none at the start and such a step ran; never while a CC for Mac the run did not start runs.
clear_app_domain() {
  [ "$DOMAIN_WAS_EMPTY" = 1 ] && [ -n "$APP_STEP_RAN" ] || return 0
  defaults read "$DOMAIN" >/dev/null 2>&1 || return 0
  if running_here CCForMac; then
    NOTE_DOMAIN="the app's defaults ($DOMAIN) were left as they are: a CC for Mac this run did not start is running in this Mac user, and they may be its"
    return 0
  fi
  defaults delete "$DOMAIN" 2>/dev/null || true
  NOTE_DOMAIN="the app's defaults ($DOMAIN), which the steps that open it write: deleted after each, as there were none before"
}

# set_dark <true|false>: the Mac's appearance, through System Events, which applies it at once.
set_dark() {
  bounded 20 osascript -e "tell application \"System Events\" to tell appearance preferences to set dark mode to $1" >/dev/null 2>&1
}

# put_back_keychains: the run's own keychains out of the search list, and the rest of it as it
# is now; never an empty list, and nothing when the list cannot be read.
put_back_keychains() {
  local now entry name names="" keep=() taken=() missing=""
  if [ "$KEYCHAINS_READ" != 1 ]; then
    PUT_BACK+=("the keychain search list: security listed none at the start, so it was left as it is: security list-keychains -d user shows it")
    return
  fi
  if ! now="$(keychain_list)"; then
    PUT_BACK+=("the keychain search list could not be read at the end, so it was left as it is: security list-keychains -d user shows it")
    return
  fi
  [ "$now" != "$KEYCHAINS_BEFORE" ] || return 0
  while IFS= read -r entry; do
    [ -n "$entry" ] || continue
    name="${entry##*/}"
    if ! printf '%s\n' "$KEYCHAINS_BEFORE" | grep -qxF -- "$entry" && case " $RUN_KEYCHAINS " in *" $name "*) true ;; *) false ;; esac; then
      taken+=("$entry")
      names="${names:+$names, }$name"
    else
      keep+=("$entry")
    fi
  done <<<"$now"
  while IFS= read -r entry; do
    printf '%s\n' "$now" | grep -qxF -- "$entry" || missing="$missing \"$entry\""
  done <<<"$KEYCHAINS_BEFORE"
  if [ "${#taken[@]}" -gt 0 ]; then
    if [ "${#keep[@]}" -eq 0 ]; then
      PUT_BACK+=("the keychain search list holds only the run's own keychains ($names), and was left so, as taking them out would empty it: logs/preflight.log shows the list as the run found it")
    elif security list-keychains -d user -s "${keep[@]}" >/dev/null 2>&1 &&
      [ "$(keychain_list)" = "$(printf '%s\n' "${keep[@]}")" ]; then
      PUT_BACK+=("the keychain search list: the run's own keychains ($names) taken out, and the rest kept as it is")
    else
      PUT_BACK+=("the keychain search list still holds the run's own keychains ($names), which could not be taken out: security list-keychains -d user shows it")
    fi
  fi
  if [ -n "$missing" ]; then
    PUT_BACK+=("the keychain search list held$missing at the start, and does not now; the check adds no keychain back: logs/preflight.log shows the list as the run found it")
  fi
}

put_back_settings() {
  local now wanted changed=""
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
  if [ "$(appearance_of "$now")" != "$(appearance_of "$STYLE_BEFORE")" ]; then
    changed=1
    if is_dark "$STYLE_BEFORE"; then set_dark true; else set_dark false; fi
    if [ "$(appearance_of "$(read_default -g AppleInterfaceStyle)")" = "$(appearance_of "$STYLE_BEFORE")" ]; then
      PUT_BACK+=("the Mac's appearance: $(appearance_of "$now") at the end, put back to $(appearance_of "$STYLE_BEFORE")")
    else
      if is_dark "$STYLE_BEFORE"; then wanted="string Dark"; else wanted=absent; fi
      if write_default -g AppleInterfaceStyle "$wanted"; then
        PUT_BACK+=("the Mac's appearance: $(appearance_of "$now") at the end, written back as $(appearance_of "$STYLE_BEFORE"), which System Events would not apply: choose it in System Settings › Appearance to see it now")
      else
        PUT_BACK+=("the Mac's appearance could not be put back to $(appearance_of "$STYLE_BEFORE"): choose it in System Settings › Appearance")
      fi
    fi
  fi
  now="$(read_default -g AppleInterfaceStyleSwitchesAutomatically)"
  if [ "$now" != "$AUTO_BEFORE" ]; then
    write_default -g AppleInterfaceStyleSwitchesAutomatically "$AUTO_BEFORE" || true
    if [ "$AUTO_BEFORE" = "boolean 1" ]; then
      PUT_BACK+=("automatic appearance (AppleInterfaceStyleSwitchesAutomatically): on at the start, and written back on, which macOS does not apply at once: choose Auto again in System Settings › Appearance")
    else
      PUT_BACK+=("automatic appearance (AppleInterfaceStyleSwitchesAutomatically): put back to $(shown "$AUTO_BEFORE")")
    fi
  elif [ "$AUTO_BEFORE" = "boolean 1" ] && [ -n "$changed" ]; then
    PUT_BACK+=("automatic appearance was on at the start, and the run changed the appearance: should the Mac not follow the time of day again, choose Auto again in System Settings › Appearance")
  fi
  put_back_keychains
  clear_app_domain
  if [ -n "${NOTE_DOMAIN:-}" ]; then PUT_BACK+=("$NOTE_DOMAIN"); fi
}

# ours_running: this Mac user's processes started from this checkout's own builds, the app and
# its core, the cores and the stub board in core/dist, RenderScreens: "<pid><tab><command>" a line.
TAB="$(printf '\t')"
ours_running() {
  local list line pid command
  # BusyBox's ps, which the test on Linux may meet, selects no user: every process there is the test's.
  list="$(ps -U "$(id -u)" -o pid= -o args= 2>/dev/null)" || list="$(ps -A -o pid= -o args= 2>/dev/null)"
  while IFS= read -r line; do
    line="${line#"${line%%[![:space:]]*}"}"
    [ -n "$line" ] || continue
    pid="${line%% *}"
    command="${line#* }"
    # BusyBox's ps puts the process's name in braces first.
    command="${command#\{*\} }"
    [ "$pid" != "$$" ] || continue
    case "$command" in
      "$APP/Contents/MacOS/"* | "$ROOT/core/dist/"* | "$ROOT/app/.build/"*) printf '%s\t%s\n' "$pid" "$command" ;;
    esac
  done <<<"$list"
}

# snapshot_before <index> <log>: what of ours runs before the step, which it leaves alone after.
STRAYS=() BEFORE_STEP=" " SWEPT=1 SWEEP_INDEX="" SWEEP_LOG=""
snapshot_before() {
  BEFORE_STEP=" $(ours_running | cut -f1 | tr '\n' ' ')"
  SWEEP_INDEX="$1" SWEEP_LOG="$2" SWEPT=""
}

# end_strays <index> <log, or ->: ends, by pid, what of ours runs now and did not before the step.
# Never by name, and never what was running before it: the owner's own, or another run's.
end_strays() {
  local pid command found=()
  while IFS="$TAB" read -r pid command; do
    [ -n "$pid" ] || continue
    case "$BEFORE_STEP" in *" $pid "*) continue ;; esac
    found+=("$pid")
    STRAYS+=("${IDS[$1]} left ${command%% -*} running (pid $pid): ended")
    if [ "$2" = - ]; then
      warn "${IDS[$1]} left ${command%% -*} running (pid $pid): ending it"
    else
      echo "mac-check: this step left ${command%% -*} running (pid $pid): ending it" >>"$2"
    fi
  done < <(ours_running)
  end_pids ${found[@]+"${found[@]}"}
  SWEPT=1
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
  if has_flag "$i" app; then APP_STEP_RAN=1; fi
  snapshot_before "$i" "$log"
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
signal_status() {
  case "$1" in
    HUP) echo 129 ;;
    INT) echo 130 ;;
    *) echo 143 ;;
  esac
}

# The lock: one run of the check at a time in a checkout, a full run or a step.
LOCK="" LOCKED=""
take_lock() {
  local holder
  LOCK="$ROOT/build/mac-check/.lock"
  mkdir -p "$ROOT/build/mac-check" || exit 1
  if ! mkdir "$LOCK" 2>/dev/null; then
    holder="$(cat "$LOCK/pid" 2>/dev/null)"
    # ps as well as kill -0: kill -0 fails on another Mac user's process, which still runs.
    # BusyBox's ps has no -p, so kill -0 alone answers there.
    if [ -n "$holder" ] && ! ps -p "$holder" >/dev/null 2>&1 && ! kill -0 "$holder" 2>/dev/null; then
      warn "build/mac-check/.lock was left by pid $holder, which runs no more: taking it"
      rm -rf "$LOCK"
    fi
    if ! mkdir "$LOCK" 2>/dev/null; then
      warn "another run of the check (pid ${holder:-not known yet}) holds build/mac-check/.lock: wait for it to end; if none runs, remove that folder"
      exit 75
    fi
  fi
  echo "$$" >"$LOCK/pid"
  LOCKED=1
}
release_lock() {
  if [ -n "$LOCKED" ]; then rm -rf "$LOCK"; fi
}

# redact: the shape of a machine key or a poll token left out, should a log have held one.
# LC_ALL=C: BSD sed in a UTF-8 locale stops at a byte that is not UTF-8, and would leave the rest
# of the log as it was.
redact() { LC_ALL=C sed -E -e 's/(ccm|pair)_[A-Za-z0-9_-]{8,}/\1_<left out>/g'; }
redact_logs() {
  local file
  [ -n "${LOGS:-}" ] || return 0
  for file in "$LOGS"/*.log; do
    [ -f "$file" ] || continue
    redact <"$file" >"$file.tmp" && mv "$file.tmp" "$file"
  done
}

# wrap_up: ends whatever still runs, sweeps what a step cut short left running, and puts back
# what the steps changed; once.
wrap_up() {
  local line
  [ -z "${WRAPPED:-}" ] || return 0
  WRAPPED=1
  trap '' INT TERM HUP
  end_under_me
  # end_pids has already waited for each stray to go, by TERM and then KILL. A pid still found
  # among ours now is most likely one macOS gave again to a process this run did not start, so
  # nothing here signals it twice.
  if [ -z "$SWEPT" ] && [ -n "$SWEEP_INDEX" ]; then end_strays "$SWEEP_INDEX" "$SWEEP_LOG"; fi
  put_back_settings
  if [ "$MODE" = run ]; then redact_logs; fi
  if [ "$MODE" = step ] && [ "${#PUT_BACK[@]}" -gt 0 ]; then
    for line in "${PUT_BACK[@]}"; do warn "put back: $line"; done
  fi
}
on_exit() {
  wrap_up
  [ -z "${WORK:-}" ] || rm -rf "$WORK"
  release_lock
}

# tidy <file>: the report as it may leave the Mac: the home folder as ~, and the shape of a
# machine key or a poll token left out, should a log have held one.
tidy() {
  local text tilde='~' home="${HOME:-}"
  text="$(cat "$1")"
  home="${home%/}"
  # bash 3.2, macOS's own, takes a pattern in quotes only as a plain variable.
  if [ -n "$home" ]; then text="${text//"$home"/$tilde}"; fi
  printf '%s\n' "$text" | redact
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
    EXIT="$(signal_status "$INTERRUPTED")"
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
    if [ "$APP_STEPS" = 1 ]; then
      echo "- The steps that drive the desktop: run, as the run was given --app-steps"
    else
      echo "- The steps that drive the desktop: skipped, as the run was not given --app-steps"
    fi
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

MODE=run ONLY="" DRY="" PREBUILT=0 APP_STEPS=0
case "${CC_MAC_CHECK_PREBUILT_CORES:-}" in 1 | true | yes) PREBUILT=1 ;; esac
case "${CC_MAC_CHECK_DEDICATED_USER:-}" in 1 | true | yes) APP_STEPS=1 ;; esac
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
    --app-steps) APP_STEPS=1 ;;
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
  say "  HOOK=$HOOK"
  say "  STUB=$STUB"
  say "  APP=$APP"
  say "  WORK=a folder of the run's own, deleted at its end"
  if [ "$PREBUILT" = 1 ]; then
    say "  PREBUILT=1: the core, cc-hook and the stub board come from core/dist, and none is built"
  else
    say "  PREBUILT=0: the core, cc-hook and the stub board are built here, with bun"
  fi
  if [ "$APP_STEPS" = 1 ]; then
    say "  APP_STEPS=1: the steps that drive the desktop run"
  else
    say "  APP_STEPS=0: the steps that drive the desktop are skipped; --app-steps runs them"
  fi
  say "Every step needs an arm64 shell, not one under Rosetta. One run at a time holds build/mac-check/.lock."
  for ((i = 0; i < ${#IDS[@]}; i++)); do
    [ -z "$ONLY" ] || [ "$ONLY" = "${IDS[$i]}" ] || continue
    if [ "$i" -lt "$turn" ]; then keyboard="off, as macOS starts"; elif [ "$i" -gt "$turn" ]; then keyboard=on; else keyboard="turned on here"; fi
    say
    say "$((i + 1)). ${IDS[$i]}: ${TITLES[$i]}"
    say "   after: ${AFTER[$i]:-nothing} · tools: ${TOOLS[$i]:-none} · permissions: ${PERMS[$i]:-none} · keyboard navigation: $keyboard"
    [ "${MINUTES[$i]}" = - ] || say "   timeout: ${MINUTES[$i]} minutes, as in CI"
    if has_flag "$i" desktop; then say "   drives the desktop: only with --app-steps, in a Mac user of its own, with the Mac left alone"; fi
    if has_flag "$i" app; then say "   opens the app: only in a Mac user with no board paired and no CC for Mac defaults, and CC for Mac not running in any Mac user"; fi
    if has_flag "$i" capture; then say "   skipped, not passed, when macOS refuses its capture"; fi
    declare -f "step_${IDS[$i]//-/_}" | sed -e '1,2d' -e '$d' -e 's/^/   /'
  done
  exit 0
fi

# --- A step, or a run ---

cd "$ROOT" || exit 1
take_lock
WORK="$(mktemp -d)"
trap on_exit EXIT
trap 'on_signal INT' INT
trap 'on_signal TERM' TERM
trap 'on_signal HUP' HUP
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
  if [ -n "$INTERRUPTED" ]; then exit "$(signal_status "$INTERRUPTED")"; fi
  run_step "$i" -
  if [ -n "$TIMED_OUT" ]; then warn "$ONLY ran out of time after ${MINUTES[$i]} minutes"; fi
  if [ -n "$INTERRUPTED" ]; then exit "$(signal_status "$INTERRUPTED")"; fi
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
  XCODE_LINE="missing: $TOOL_REASON" XCODE_SHORT="no Xcode 26 or 27" SWIFT_LINE="missing, with Xcode"
fi
if [ "$PREBUILT" = 1 ] && command -v bun >/dev/null 2>&1; then
  BUN_LINE="$(bun --version 2>/dev/null || echo "does not answer"), for herdr-core's fetch only: the core, cc-hook and the stub board came from core/dist"
elif [ "$PREBUILT" = 1 ]; then
  BUN_LINE="missing, and needed for herdr-core's fetch: the core, cc-hook and the stub board came from core/dist"
elif command -v bun >/dev/null 2>&1; then
  BUN_LINE="$(bun --version 2>/dev/null || echo "does not answer"), and core/package.json pins $(bun_pin)"
else
  BUN_LINE="missing; core/package.json pins $(bun_pin)"
fi

# Awake until the run ends: a Mac asleep stops a step halfway.
if command -v caffeinate >/dev/null 2>&1; then caffeinate -dimsu -w "$$" >/dev/null 2>&1 & fi

say "CC for Mac: the Mac check, at $SHORT$DIRTY, into $RUN"
say "Run it from a Mac user of its own, an Administrator, and leave the Mac alone until it ends."
if [ "$APP_STEPS" = 1 ]; then
  say "With --app-steps, steps open CC for Mac and the Finder, send keys and clicks through System Events,"
  say "change dark mode and take whole-screen pictures, into capture/ and screens/menu/."
else
  say "Without --app-steps, the five steps that drive the desktop are skipped, so the run cannot exit 0."
fi
settings_before | tee -a "$LOGS/preflight.log"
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
