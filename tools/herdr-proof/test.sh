#!/usr/bin/env bash
# Tests the herdr-core proof (CC-8) where the terminal proof's harness does not run: its
# own unit tests, then every case against the pinned hc and the stand-in harness, each in
# a scratch core of its own. Logout and reboot are not done: the logout is resumed as if
# it had been, and the reboot is played by killing the scratch core's own processes and
# removing its runtime directory, as a restart would. It checks that nothing is left.
#
#   tools/herdr-proof/test.sh [--archive <herdr-core tarball for this machine>]
#
# Without --archive the proof downloads the pinned release and checks it.
set -euo pipefail

here=$(cd "$(dirname "$0")" && pwd)
bun=${BUN:-bun}
fetch=()
if [ "${1-}" = --archive ]; then
  fetch=(--archive "$2" --offline)
fi

"$bun" test "$here/proof.test.ts"

out=$(mktemp -d "${TMPDIR:-/tmp}/cc-herdr-proof-XXXXXX")
trap 'rm -rf "$out"' EXIT
runtimes_before=$(find /tmp -maxdepth 1 -name 'ccp-*' 2> /dev/null | sort)
session="cc8-test-$$"
proof=("$bun" "$here/proof.ts")

"${proof[@]}" run --stand-in --session "$session" --samples 2 --out "$out" "${fetch[@]}"
dir=$(find "$out" -mindepth 1 -maxdepth 1 -type d -name '*Z')
"${proof[@]}" prepare logout "$dir"
"${proof[@]}" resume "$dir"

"${proof[@]}" prepare reboot "$dir"
# A restart ends every process of the scratch core, and empties /tmp.
read -r runtime core sessions < <("$bun" -e '
  const p = JSON.parse(await Bun.file(process.argv[1]).text());
  const s = Object.values(p.sessions);
  console.log(p.scratch.runtime, s[0].before.core.pid, s.map((x) => x.before.session.pid).join(","));
' "$dir/pending.json")
holders=$(pgrep -P "$core" || true)
for pid in ${sessions//,/ }; do pkill -KILL -s "$pid" || true; done
# shellcheck disable=SC2086 # one word a holder
kill -KILL "$core" $holders 2> /dev/null || true
case $runtime in /tmp/ccp-*) rm -rf "$runtime" ;; esac
sleep 0.5
"${proof[@]}" resume "$dir"

report="$dir/report.md"
failures=0
expect() {
  if ! grep -qF -- "$1" "$report"; then
    echo "not in the report: $1" >&2
    failures=$((failures + 1))
  fi
}
for title in "Harness window closed" "App quit" "App killed with kill -9" "Logout"; do
  for renderer in fullscreen classic; do
    # Survived, survived, two times, under the threshold, matches before, matches hc read.
    if ! grep -qE "^\| $title \| $renderer \| yes \| yes \| [0-9.]+ ms \| [0-9.]+ ms \| yes \| yes \| yes \|$" "$report"; then
      echo "not recorded as expected: $title, $renderer" >&2
      failures=$((failures + 1))
    fi
  done
done
for renderer in fullscreen classic; do
  if ! grep -qE "^\| Reboot \| $renderer \| \*\*no\*\* \| \*\*no\*\* \| [0-9.]+ ms \| [0-9.]+ ms \| yes \| \*\*no\*\* \| yes \|$" "$report"; then
    echo "the played reboot is not recorded as one: $renderer" >&2
    failures=$((failures + 1))
  fi
done
expect "- fullscreen: 26 markers on the repainted screen, 0 only in the history hc read --lines gives, 19 nowhere. As expected"
expect "- classic: 34 markers on the repainted screen, 11 only in the history hc read --lines gives, 0 nowhere. As expected"
expect "A program inside a session listed the core's sessions: yes."
expect "Another process of the same user, knowing only the socket's path, listed them: yes."
expect "it offers terminal.send, terminal.keys, terminal.interrupt, machine.exec, terminal.run."
expect "- hello: version 0.1.23, generation 1; generation 2 refused"
expect "hc schema against the guard's table: the same 36 methods, version 0.1.23."
expect "This run used the stand-in harness"
expect "waiting for nothing"

if [ -e "$dir/pending.json" ]; then
  echo "a case was left prepared" >&2
  failures=$((failures + 1))
fi
if pgrep -xf "sleep 86399" > /dev/null; then
  echo "an attach left the sleep that held its input:" >&2
  pgrep -axf "sleep 86399" >&2
  failures=$((failures + 1))
fi
if pgrep -f "$out" > /dev/null; then
  echo "processes of the run are still running:" >&2
  pgrep -af "$out" >&2
  failures=$((failures + 1))
fi
runtimes_after=$(find /tmp -maxdepth 1 -name 'ccp-*' 2> /dev/null | sort)
if [ "$runtimes_after" != "$runtimes_before" ]; then
  echo "a scratch runtime directory was left in /tmp" >&2
  failures=$((failures + 1))
fi

if [ "$failures" -ne 0 ]; then
  echo "The proof did not run as expected: $failures failures. The report:" >&2
  cat "$report" >&2
  exit 1
fi
echo "The proof ran every case against the pinned hc and the stand-in harness, and left nothing running."
