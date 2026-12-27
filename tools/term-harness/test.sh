#!/usr/bin/env bash
# The test of record.sh and pty-bench.sh, on Linux (CC-4): what each refuses, and what
# record.sh would run and write, by its --dry-run. Neither records nor builds anything here;
# the Swift half of the harness has its own tests (swift test).
#
#   tools/term-harness/test.sh
set -uo pipefail

here="$(cd "$(dirname "$0")" && pwd -P)"
repo="$(cd "$here/../.." && pwd -P)"
work="$(cd "$(mktemp -d)" && pwd -P)"
failures=0
trap 'rm -rf "$work"' EXIT

ok() { echo "ok - $*"; }
not_ok() {
  echo "not ok - $*"
  failures=$((failures + 1))
}
# expect <label> <status> <command>...: the command exits with that status.
expect() {
  local label="$1" want="$2" got
  shift 2
  "$@" >"$work/out" 2>"$work/err"
  got=$?
  if [ "$got" = "$want" ]; then ok "$label"; else not_ok "$label (exit $got, wanted $want: $(cat "$work/err"))"; fi
}
has() { grep -qF -- "$2" "$1"; }
check() {
  local label="$1"
  shift
  if "$@"; then ok "$label"; else not_ok "$label"; fi
}

record="$here/record.sh"
bench="$here/pty-bench.sh"

expect "record.sh wants a renderer and a path" 64 "$record"
expect "record.sh knows two renderers" 64 "$record" metal "$work/s.rec"
expect "record.sh takes claude's arguments after --" 64 "$record" classic "$work/s.rec" --verbose
expect "record.sh refuses a recording inside the repository" 64 "$record" --dry-run classic "$repo/session.rec"
check "it says why" has "$work/err" "never committed"
expect "record.sh refuses a folder inside the repository by another name" 64 \
  "$record" --dry-run classic "$here/../../docs/s.rec"
touch "$work/taken.rec"
expect "record.sh never overwrites a recording" 64 "$record" --dry-run classic "$work/taken.rec"
touch "$work/noted.rec.json"
expect "record.sh never overwrites a note" 64 "$record" --dry-run classic "$work/noted.rec"
expect "record.sh needs the folder to exist" 64 "$record" --dry-run classic "$work/missing/s.rec"

expect "a classic dry run" 0 env TERM_HARNESS_SIZE="40 120" TERM='xterm"256' TERM_PROGRAM=Apple_Terminal \
  "$record" --dry-run classic "$work/classic.rec" -- --verbose
check "it runs claude with the alternate screen off" \
  has "$work/out" "would record: script -q -r -F $work/classic.rec env CLAUDE_CODE_DISABLE_ALTERNATE_SCREEN=1 claude --verbose"
sed -n '/^{/,/^}/p' "$work/out" >"$work/note.json"
check "its note is JSON with the size, the renderer and TERM escaped" \
  test "$(jq -r '"\(.renderer) \(.cols) \(.rows) \(.term) \(.termProgram)"' "$work/note.json")" = 'classic 120 40 xterm"256 Apple_Terminal'
check "its note has the keys the harness reads" \
  test "$(jq -r 'keys | join(",")' "$work/note.json")" = "claudeCodeVersion,cols,macOSVersion,recordedAt,renderer,rows,term,termProgram"
check "a dry run writes nothing" test ! -e "$work/classic.rec" -a ! -e "$work/classic.rec.json"

expect "a fullscreen dry run" 0 env TERM_HARNESS_SIZE="50 200" "$record" --dry-run fullscreen "$work/full.rec"
check "it runs claude without the classic setting" \
  has "$work/out" "env -u CLAUDE_CODE_DISABLE_ALTERNATE_SCREEN claude"
sed -n '/^{/,/^}/p' "$work/out" >"$work/note.json"
check "its note says fullscreen at 200x50" \
  test "$(jq -r '"\(.renderer) \(.cols)x\(.rows)"' "$work/note.json")" = "fullscreen 200x50"

if [ "$(uname -s)" != Darwin ]; then
  expect "record.sh records on a Mac only" 69 "$record" classic "$work/real.rec"
  expect "pty-bench.sh runs on a Mac only" 69 "$bench" "$work/bench"
fi
expect "pty-bench.sh takes one folder" 64 "$bench" "$work/a" "$work/b"

if [ "$failures" -gt 0 ]; then
  echo "$failures failed"
  exit 1
fi
echo "all passed"
