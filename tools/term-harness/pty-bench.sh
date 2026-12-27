#!/usr/bin/env bash
# Runs SwiftTerm's own PTY benchmark on this Mac, at the SwiftTerm the harness pins, so
# CC-4's results sit next to the numbers SwiftTerm measures itself (docs/proofs/terminal.md).
#
#   tools/term-harness/pty-bench.sh [--quick] [<output folder>]
#
# The benchmark is SwiftTerm's sample app, MacTerminal, in its baseline mode: it opens a
# window with a terminal running a shell of its own, types each workload's command into that
# shell (its own, never one of yours), floods the terminal with the vtebench workloads and
# prints one PTYBENCH line per workload (throughput in MB/s, frames, renders, the p99 of
# frame refreshes and of stalls), then a report between ===BASELINE-BEGIN=== and
# ===BASELINE-END===. The harness takes no part in it: it is SwiftTerm's number, measured
# SwiftTerm's way, with SwiftTerm's profiling on.
#
# What it does:
#   1. clones SwiftTerm at the pinned tag into $TERM_HARNESS_WORK (by default
#      ~/Library/Caches/cc-term-harness), once, and checks the checkout is the pinned revision;
#   2. builds MacTerminal in Release with xcodebuild, unsigned, into that folder;
#   3. runs it under caffeinate with the Core Graphics renderer, as the harness draws, every
#      workload five times (--quick: SwiftTerm's quick set, once), each workload given 60
#      seconds;
#   4. writes everything it printed to pty-bench.log and the PTYBENCH lines to
#      pty-bench.txt, in the output folder: by default build/term-harness/pty-bench-<UTC time>/
#      in this checkout, which git ignores.
#
# Leave the Mac alone while it runs, with its window in front: a hidden window stops
# SwiftTerm drawing. SwiftTerm puts one pass of the full set near 40 seconds and of the quick
# set near 20, so the five passes take a few minutes, and the build a few more the first
# time. It needs Xcode and git, and the network to clone SwiftTerm once.
#
# Exit status: 0 when the benchmark finished, 1 when the build or the benchmark failed (3 is
# MacTerminal's own time-out), 64 for a usage error, 69 when something it needs is missing.
set -uo pipefail

# The SwiftTerm Package.resolved pins. RepositoryTests keeps these in step with it.
swiftterm_tag=v1.99.6
swiftterm_revision=2ac12e98beadedc67cd56e622285a38f369075b8

here="$(cd "$(dirname "$0")" && pwd -P)"
repo="$(cd "$here/../.." && pwd -P)"

baseline=all
repeat=5
if [ "${1:-}" = "--quick" ]; then
  baseline=quick
  repeat=1
  shift
fi
[ $# -le 1 ] || {
  echo "usage: tools/term-harness/pty-bench.sh [--quick] [<output folder>]" >&2
  exit 64
}
out="${1:-$repo/build/term-harness/pty-bench-$(date -u +%Y%m%dT%H%M%SZ)}"

if [ "$(uname -s)" != "Darwin" ]; then
  echo "pty-bench.sh: SwiftTerm's benchmark is a Mac app; run it on a Mac" >&2
  exit 69
fi
for tool in git xcodebuild caffeinate; do
  if ! command -v "$tool" >/dev/null 2>&1; then
    echo "pty-bench.sh: no $tool on PATH" >&2
    exit 69
  fi
done

work="${TERM_HARNESS_WORK:-$HOME/Library/Caches/cc-term-harness}"
source="$work/SwiftTerm-$swiftterm_tag"
derived="$work/DerivedData-$swiftterm_tag"
mkdir -p "$work" "$out" || exit 1

if [ ! -d "$source/.git" ]; then
  echo "pty-bench.sh: cloning SwiftTerm $swiftterm_tag into $source" >&2
  git clone --quiet --depth 1 --branch "$swiftterm_tag" https://github.com/migueldeicaza/SwiftTerm.git "$source" || exit 1
fi
actual="$(git -C "$source" rev-parse HEAD)"
if [ "$actual" != "$swiftterm_revision" ]; then
  echo "pty-bench.sh: $source is at $actual, not $swiftterm_revision; remove it and run again" >&2
  exit 1
fi

echo "pty-bench.sh: building MacTerminal (Release)" >&2
if ! xcodebuild -project "$source/TerminalApp/MacTerminal.xcodeproj" -scheme MacTerminal \
  -configuration Release -derivedDataPath "$derived" CODE_SIGNING_ALLOWED=NO build \
  >"$out/build.log" 2>&1; then
  echo "pty-bench.sh: the build failed; the end of $out/build.log:" >&2
  tail -n 30 "$out/build.log" >&2
  exit 1
fi
app="$derived/Build/Products/Release/MacTerminal.app/Contents/MacOS/MacTerminal"

echo "pty-bench.sh: running the $baseline set, $repeat time(s) each; leave the Mac alone" >&2
SWIFTTERM_PROFILE_STATS=1 SWIFTTERM_BASELINE="$baseline" SWIFTTERM_BASELINE_REPEAT="$repeat" \
  SWIFTTERM_BASELINE_LABEL="cc-4-$(sw_vers -productVersion)" SWIFTTERM_BASELINE_TIMEOUT=60 SWIFTTERM_METAL=0 \
  caffeinate -dimsu "$app" >"$out/pty-bench.log" 2>&1
status=$?

grep '^PTYBENCH' "$out/pty-bench.log" >"$out/pty-bench.txt"
{
  echo "SwiftTerm $swiftterm_tag ($swiftterm_revision), MacTerminal Release, Core Graphics"
  echo "Mac: $(sysctl -n hw.model) $(sysctl -n machdep.cpu.brand_string), macOS $(sw_vers -productVersion) ($(sw_vers -buildVersion))"
  echo "set: $baseline, repeat: $repeat, exit status: $status"
} >"$out/about.txt"
echo "pty-bench.sh: $(wc -l <"$out/pty-bench.txt" | tr -d ' ') PTYBENCH lines in $out/pty-bench.txt" >&2
[ "$status" = 0 ] || exit 1
exit 0
