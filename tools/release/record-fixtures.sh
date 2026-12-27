#!/usr/bin/env bash
# Records the Mac check reports the release's tests read (CC-53), into tools/release/fixtures/mac-check/:
# real report.md files, each written by tools/mac-check.sh itself in a checkout of its own, with
# tools/mac-check/standin.sh for every Mac command it runs, as tools/mac-check/test.sh runs it.
#
#   tools/release/record-fixtures.sh
#
#   passing.md        --app-steps, every step passed: exit 0
#   failed.md         --app-steps, check-no-keys failed (and zip, which follows only a run with every
#                     step passed, skipped): exit 1
#   skipped.md        --app-steps with no ditto, so zip skipped and nothing failed: exit 2
#   no-app-steps.md   no --app-steps: the steps that drive the desktop skipped: exit 2
#   dirty.md          --app-steps, every step passed, on a tree with a change not committed: exit 0
#
# A report names the commit it ran at, here the recording checkout's: the tests put HEAD's in its
# place, but for the case of a report that names another commit. Record them again whenever
# tools/mac-check.sh changes its steps or its report: tools/release/release.test.ts fails until the
# reports hold the steps tools/mac-check.sh --list names.
set -uo pipefail

here="$(cd "$(dirname "$0")" && pwd -P)"
repo="$(cd "$here/../.." && pwd -P)"
standin="$repo/tools/mac-check/standin.sh"
fixtures="$here/fixtures/mac-check"
work="$(mktemp -d)" || exit 1
if [ -z "$work" ] || [ ! -d "$work" ]; then
  echo "record-fixtures.sh: mktemp made no folder" >&2
  exit 1
fi
work="$(cd "$work" && pwd -P)" || exit 1
mark=".record-fixtures"
: >"$work/$mark" || exit 1
cleanup() { if [ -f "$work/$mark" ]; then rm -rf "$work"; fi; }
trap cleanup EXIT
mkdir -p "$fixtures"

# record <fixture> <what the run lacks: none, ditto or a change> <VAR=value…> -- <arguments>
record() {
  local fixture="$1" lack="$2" case_dir name tree bin state report status
  shift 2
  local vars=()
  while [ $# -gt 0 ] && [ "$1" != -- ]; do
    vars+=("$1")
    shift
  done
  [ $# -eq 0 ] || shift
  case_dir="$work/$fixture"
  tree="$case_dir/home/cc-app" bin="$case_dir/bin" state="$case_dir/state"
  mkdir -p "$tree/tools/render" "$tree/tools/capture-menu" "$tree/app/scripts" "$tree/core" \
    "$tree/vendor/design-system/fonts" "$tree/app/Sources/CCStudioModel/Resources" "$bin" "$state"
  cp "$repo/tools/mac-check.sh" "$tree/tools/mac-check.sh"
  cp "$repo/core/package.json" "$tree/core/package.json"
  for name in make-app.sh restart-smoke.sh smoke.sh appearance-smoke.sh; do ln -s "$standin" "$tree/app/scripts/$name"; done
  ln -s "$standin" "$tree/tools/check-no-keys.test.sh"
  ln -s "$standin" "$tree/tools/capture-menu/capture.sh"
  ln -s "$standin" "$tree/tools/render/compare.sh"
  for name in OFL-PlusJakartaSans.txt PlusJakartaSans-Light.ttf PlusJakartaSans-Medium.ttf \
    PlusJakartaSans-Regular.ttf PlusJakartaSans-SemiBold.ttf; do
    echo "$name" >"$tree/vendor/design-system/fonts/$name"
  done
  echo '"title" = "Set up CC for Mac";' >"$tree/app/Sources/CCStudioModel/Resources/Onboarding.strings"
  printf '%s\n' "/build/" >"$tree/.gitignore"
  (cd "$tree" && git -c init.defaultBranch=main init -q && git add -A &&
    git -c user.name=test -c user.email=test@example.com commit -q -m "the stand-in checkout") || return 1
  [ "$lack" != change ] || echo "a change not committed" >"$tree/core/notes.txt"
  for name in defaults osascript swift swiftc xcodebuild xcode-select sw_vers uname id caffeinate bun codesign \
    security pgrep log plutil screencapture ditto open iconutil sips sample uuidgen jq mkfifo otool; do
    [ "$lack" = "$name" ] || ln -s "$standin" "$bin/$name"
  done
  ln -s "$(command -v bash)" "$bin/bash"
  printf '    "%s"\n' "/Users/owner/Library/Keychains/login.keychain-db" >"$state/keychains"
  : >"$state/calls.log"
  (cd "$tree" && env -i PATH="$bin:/usr/bin:/bin" HOME="$case_dir/home" STANDIN_STATE="$state" \
    ${vars[@]+"${vars[@]}"} tools/mac-check.sh "$@") >"$case_dir/out" 2>&1
  status=$?
  report="$(find "$tree/build/mac-check" -mindepth 2 -maxdepth 2 -name report.md 2>/dev/null | sort | tail -1)"
  if [ -z "$report" ]; then
    echo "record-fixtures.sh: $fixture: the run wrote no report.md (exit $status)" >&2
    cat "$case_dir/out" >&2
    return 1
  fi
  cp "$report" "$fixtures/$fixture.md"
  echo "$fixture.md: exit $status, $(sed -n 3p "$report")"
}

failed=0
record passing none -- --app-steps || failed=1
record failed none STANDIN_FAIL=check-no-keys.test.sh -- --app-steps || failed=1
record skipped ditto -- --app-steps || failed=1
record no-app-steps none -- || failed=1
record dirty change -- --app-steps || failed=1
[ "$failed" = 0 ] || exit 1
