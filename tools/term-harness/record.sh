#!/usr/bin/env bash
# Records a Claude Code session as terminal bytes for CC-4's measurement, with macOS's
# `script -r`, under one of its two renderers (docs/proofs/terminal.md says how the
# recordings are used).
#
#   tools/term-harness/record.sh fullscreen|classic <recording> [-- <claude arguments>...]
#   tools/term-harness/record.sh --dry-run fullscreen|classic <recording> [-- ...]
#
# fullscreen runs Claude Code as it starts by default, on the alternate screen, with
# CLAUDE_CODE_DISABLE_ALTERNATE_SCREEN taken out of its environment; classic runs it with
# CLAUDE_CODE_DISABLE_ALTERNATE_SCREEN=1, in the normal screen and its scrollback.
#
# The recording holds every byte Claude Code drew and every key the person pressed, a
# password typed into a prompt included: `script -r` records input whatever its flags. So it
# is the person's, and it stays on their Mac:
#   - the recording must be outside this repository, and must not exist yet;
#   - it is written readable by its owner only (umask 077, then mode 600);
#   - nothing here uploads it, and it is never committed. The harness reads it in place and
#     its results name the file and its SHA-256, never a byte of input.
#
# script -r records no window size, so this writes `<recording>.json` next to it: the
# renderer, the terminal's columns and rows when recording began, the time, Claude Code's
# and macOS's versions, TERM and TERM_PROGRAM. The harness replays at that size. Do not
# resize the window while recording, and do not run /clear in the classic renderer: it
# erases the scrollback the memory and find criteria read.
#
# --dry-run checks the arguments and prints what it would run and write, recording nothing;
# test.sh runs it on Linux. Exit status: 0 when the recording was written, 1 when script
# or Claude Code failed, 64 for a usage error, 69 when something it needs is missing.
set -uo pipefail

here="$(cd "$(dirname "$0")" && pwd -P)"
repo="$(cd "$here/../.." && pwd -P)"

usage() {
  echo "usage: tools/term-harness/record.sh [--dry-run] fullscreen|classic <recording> [-- <claude arguments>...]" >&2
  exit 64
}

dry_run=0
if [ "${1:-}" = "--dry-run" ]; then
  dry_run=1
  shift
fi
[ $# -ge 2 ] || usage
renderer="$1"
recording="$2"
shift 2
case "$renderer" in
  fullscreen | classic) ;;
  *) usage ;;
esac
if [ $# -gt 0 ]; then
  [ "$1" = "--" ] || usage
  shift
fi

# The recording's absolute path, through any symbolic link in its folder.
folder="$(dirname "$recording")"
if ! folder="$(cd "$folder" 2>/dev/null && pwd -P)"; then
  echo "record.sh: no folder $(dirname "$recording")" >&2
  exit 64
fi
recording="$folder/$(basename "$recording")"
sidecar="$recording.json"

case "$recording/" in
  "$repo"/*)
    echo "record.sh: $recording is inside the repository; a recording holds the person's input and is never committed: write it elsewhere, such as ~/term-harness/" >&2
    exit 64
    ;;
esac
if [ -e "$recording" ] || [ -e "$sidecar" ]; then
  echo "record.sh: $recording or its note already exists; choose another name" >&2
  exit 64
fi

# A JSON string: quotes and backslashes escaped, control characters dropped.
json_string() {
  local value="$1"
  value="${value//\\/\\\\}"
  value="${value//\"/\\\"}"
  value="$(printf '%s' "$value" | LC_ALL=C tr -d '\000-\037')"
  printf '"%s"' "$value"
}

if [ "$dry_run" = 1 ]; then
  size="${TERM_HARNESS_SIZE:-24 80}"
  claude_version="(not asked in a dry run)"
  macos_version="(not asked in a dry run)"
else
  if [ "$(uname -s)" != "Darwin" ]; then
    echo "record.sh: records with macOS's script -r, so it runs on a Mac" >&2
    exit 69
  fi
  if ! command -v claude >/dev/null 2>&1; then
    echo "record.sh: no claude on PATH" >&2
    exit 69
  fi
  if ! size="$(stty size </dev/tty 2>/dev/null)"; then
    echo "record.sh: cannot read the terminal's size: run it in a terminal" >&2
    exit 69
  fi
  claude_version="$(claude --version 2>/dev/null | head -n 1)"
  macos_version="$(sw_vers -productVersion 2>/dev/null) ($(sw_vers -buildVersion 2>/dev/null))"
fi
rows="${size% *}"
cols="${size#* }"

if [ "$renderer" = classic ]; then
  run=(env CLAUDE_CODE_DISABLE_ALTERNATE_SCREEN=1 claude "$@")
else
  run=(env -u CLAUDE_CODE_DISABLE_ALTERNATE_SCREEN claude "$@")
fi
note="{
  \"renderer\": $(json_string "$renderer"),
  \"cols\": $cols,
  \"rows\": $rows,
  \"recordedAt\": $(json_string "$(date -u +%Y-%m-%dT%H:%M:%SZ)"),
  \"claudeCodeVersion\": $(json_string "$claude_version"),
  \"macOSVersion\": $(json_string "$macos_version"),
  \"term\": $(json_string "${TERM:-}"),
  \"termProgram\": $(json_string "${TERM_PROGRAM:-}")
}"

if [ "$dry_run" = 1 ]; then
  echo "would record: script -q -r -F $recording ${run[*]}"
  echo "would write $sidecar:"
  echo "$note"
  exit 0
fi

umask 077
printf '%s\n' "$note" >"$sidecar"
chmod 600 "$sidecar"

cat >&2 <<EOF
record.sh: recording Claude Code ($renderer renderer) at ${cols}x${rows} to
  $recording
It records every key you press, so type nothing you would not keep in a file. Use Claude
Code as you would for a long session; do not resize this window$([ "$renderer" = classic ] && echo " or run /clear"). Quit Claude
Code to stop recording.
EOF

# -q: no start and end lines in the recording. -r: timestamped records. -F: write each record
# out as it comes, so a recording cut short is still whole up to there.
script -q -r -F "$recording" "${run[@]}"
status=$?
chmod 600 "$recording" 2>/dev/null

if [ ! -s "$recording" ]; then
  echo "record.sh: script wrote no recording (exit status $status)" >&2
  exit 1
fi
alternate=0
if LC_ALL=C grep -q $'\e\\[?1049h' "$recording"; then alternate=1; fi
if [ "$renderer" = fullscreen ] && [ "$alternate" = 0 ]; then
  echo "record.sh: warning: the session never entered the alternate screen; it is not a fullscreen recording" >&2
fi
if [ "$renderer" = classic ] && [ "$alternate" = 1 ]; then
  echo "record.sh: warning: the session entered the alternate screen; it is not a classic recording" >&2
fi
echo "record.sh: wrote $recording ($(wc -c <"$recording" | tr -d ' ') bytes) and $sidecar" >&2
[ "$status" = 0 ] || exit 1
exit 0
