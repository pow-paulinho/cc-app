#!/usr/bin/env bash
# The test of tools/codex-proof/run.sh, on Linux (CC-54). Codex is never run: every session
# is test/standin-codex.sh, which plays one with the payload, the JSONL events and the OSC
# 7501 reports the source documents, canaries planted in every one of them and in what it
# writes to Codex's home. The notify program, the listener, the session runner, the
# snapshots and the analyser are the real ones, and so is herdr-core: the pinned release,
# fetched and checked as CC-8's proof does (CODEX_PROOF_HC_ARCHIVE names a downloaded
# archive to use instead).
#
# It checks that the dry run runs nothing; that off a Mac run.sh refuses any codex but a
# marked stand-in, even with one on PATH; that a full run starts each exec session as
# `codex exec --json --ephemeral --skip-git-repo-check --sandbox read-only -c … "<prompt>"`
# in the scratch folder, with notify given by -c only to the runs that get it, and each TUI
# session under herdr-core the same way; that it records what each kind of run brings, the
# terminal states herdr-core keeps among it; that it keeps no value, no canary, thread id
# or path, in anything it wrote, by a check that finds each one planted in a copy and never
# takes the run's own start for one, at any hour; that it changes no setting in Codex's
# home and finds one that changes; that it leaves the home folder, /tmp and the process
# table as it found them; and that SIGTERM to run.sh ends the session it runs and still
# writes the report.
#
#   tools/codex-proof/test.sh
#
# CODEX_PROOF_TEST_BASH names a bash to run run.sh with in place of its own #!: macOS's bash
# is 3.2, and a bash 3.2 here checks that run.sh asks no more of it.
set -uo pipefail

here="$(cd "$(dirname "$0")" && pwd -P)"
work="$(mktemp -d "${TMPDIR:-/tmp}/codex-proof-test.XXXXXX")" && work="$(cd "$work" && pwd -P)"
case "$work" in
  */codex-proof-test.*) ;;
  *)
    echo "codex-proof test: could not make a folder of its own" >&2
    exit 1
    ;;
esac
bun="${CODEX_PROOF_BUN:-$(command -v bun 2>/dev/null || echo /root/.bun/bin/bun)}"
standin="$here/test/standin-codex.sh"
failures=0

# What this test started in the background, by pid, to end should a check leave it running.
# run.sh ends its own sessions, listener and scratch core; nothing else is ever signalled.
started=()
cleanup() {
  local pid
  for pid in ${started[@]+"${started[@]}"}; do kill -TERM "$pid" 2>/dev/null; done
  if [ -f "$work/p/herdr/scratch.json" ]; then
    "$bun" "$here/herdr.ts" stop --private "$work/p" >/dev/null 2>&1
  fi
  rm -rf "${work:?}"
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
count() { # file pattern
  if [ -f "$1" ]; then grep -cF -- "$2" "$1"; else echo 0; fi
}
verdict() { # report threshold verdict
  grep -E "^\| $2 " "$1" | grep -qF "| **$3** |"
}

# Each case has a fresh private folder, results and home. The home holds a setting of the
# person's, which no run may change.
fresh() {
  rm -rf "${work:?}/p" "${work:?}/results" "${work:?}/home"
  mkdir -p "$work/home/.codex" "$work/home/.standin"
  printf 'model = "CANARY-SETTING"\nnotify = ["/home/someone/bin/their-notify.sh", "--token", "CANARY-TOKEN"]\n' >"$work/home/.codex/config.toml"
  : >"$work/home/.standin/calls"
}

# run.sh with the stand-in, in a home of its own. Bun keeps a cache of what it compiles in the
# home folder; it is turned off here so that the home check sees only what run.sh writes.
proof_env=(
  HOME="$work/home" CODEX_PROOF_PRIVATE="$work/p" CODEX_PROOF_RESULTS="$work/results"
  CODEX_PROOF_CODEX="$standin" CODEX_PROOF_BUN="$bun" CODEX_PROOF_SIGINT_AFTER=2 CODEX_PROOF_RUN_LIMIT=30
  CODEX_PROOF_HOLD=2 BUN_RUNTIME_TRANSPILER_CACHE_PATH=0
)
test_bash="${CODEX_PROOF_TEST_BASH:-}"
run_sh=(${test_bash:+"$test_bash"} "$here/run.sh")
proof() { env "${proof_env[@]}" "${run_sh[@]}" "$@"; }

latest() { cat "$work/results/latest"; }

# The day and the time in the name of each session file the stand-in writes to Codex's home,
# named as Codex names a rollout: sessions/<day>/rollout-<time>-<id>.jsonl (standin-codex.sh).
# Both are in another century, which no clock of the run's own records (CC-71). Looked for as
# "2026-12-27T10", the check took the run's own start, in meta.json and report.md, for one in
# every run from 10:00 to 10:59 UTC on 2026-12-27.
fixture_day="1999/01/02"
fixture_time="1999-01-02T03-04-05"

# Nothing a session carried, in anything the run wrote: no canary, no thread id, no path,
# no date from a file's name. harness.log names the private folder as its own setting, so
# the paths are looked for in the rest. The person's notify program is named by its file
# name, as designed, and never by its folder or arguments.
keeps_no_values() {
  local results="$1" file
  if grep -rlE 'CANARY' "$results" >/dev/null; then
    grep -rlE 'CANARY' "$results" | sed 's/^/    holds a value: /'
    return 1
  fi
  for file in "$results"/*; do
    [ "$(basename "$file")" != harness.log ] || continue
    if grep -qF -e "$work/p" -e "$work/home" -e "someone" -e "$fixture_day" -e "$fixture_time" "$file"; then
      echo "    $(basename "$file") holds a path or a name"
      return 1
    fi
  done
  return 0
}

# A copy of a run's results, with one line added to one of its files: keeps_no_values must find
# each value a session carried that is planted so, and nothing of the run's own.
planted="$work/copy"
plant() { # results file line
  rm -rf "${planted:?}"
  cp -R "$1" "$planted" && printf '%s\n' "$3" >>"$planted/$2"
}
finds_the_value() { ! keeps_no_values "$planted" >/dev/null; }

calls_are_sessions_as_specified() {
  # Every call but --version: the subcommand and flags of its kind, the two -c every session
  # gets, -c notify only to the runs that get it (naming the notify program, the socket and
  # the run), the prompt last, and nothing that persists trust or lifts the sandbox.
  # shellcheck disable=SC2016 # the script's own template string
  "$bun" -e '
    const [calls, privateFolder] = process.argv.slice(1);
    const lines = require("fs").readFileSync(calls, "utf8").split("\n").filter(Boolean).map(JSON.parse);
    const exec = ["exec", "--json", "--ephemeral", "--skip-git-repo-check", "--sandbox", "read-only"];
    const tui = ["--no-daemon", "--sandbox", "read-only", "--ask-for-approval", "on-request", "-c", "approvals_reviewer=\"user\""];
    const common = ["-c", "history.persistence=\"none\"", "-c", "check_for_update_on_startup=false"];
    let bad = 0, sessions = 0, withNotify = 0;
    for (const argv of lines) {
      if (argv[0] === "--version") continue;
      sessions++;
      const head = argv[0] === "exec" ? exec : tui;
      let ok = JSON.stringify(argv.slice(0, head.length + 4)) === JSON.stringify([...head, ...common]);
      const rest = argv.slice(head.length + 4, -1);
      const notify = rest.indexOf("-c") === 0 ? JSON.parse(rest[1].replace(/^notify=/, "")) : null;
      if (notify) {
        withNotify++;
        ok &&= notify.length === 3 && notify[0] === privateFolder + "/bin/notify" && notify[1] === privateFolder + "/l.sock" && /^[a-z-]+-\d\d$/.test(notify[2]);
      }
      ok &&= !argv.some((a) => /^--(trust|full-auto|yolo|dangerously)/.test(a)) && !argv.at(-1).startsWith("-");
      if (!ok) { bad++; console.log("    a call out of shape: " + JSON.stringify(argv.slice(0, 8))); }
    }
    console.log(`    ${sessions} sessions, ${withNotify} given notify`);
    process.exit(bad === 0 && sessions > 0 ? 0 : 1);
  ' "$work/home/.standin/calls" "$work/p"
}

mode_of() { stat -c '%a' "$1" 2>/dev/null || stat -f '%Lp' "$1"; }
runtimes() { find /tmp -maxdepth 1 -name 'ccp-*' 2>/dev/null | sort; }
no_process_left() {
  if pgrep -f "$work/" >/dev/null; then
    pgrep -af "$work/" | sed 's/^/    still running: /'
    return 1
  fi
}

wait_for() { # seconds test...
  local tries=$(($1 * 10))
  shift
  while ! "$@"; do
    tries=$((tries - 1))
    [ "$tries" -gt 0 ] || return 1
    sleep 0.1
  done
}

echo "# shellcheck"
check "shellcheck passes run.sh, test.sh and the stand-in" shellcheck "$here/run.sh" "$here/test.sh" "$standin"

echo "# the dry run"
fresh
out="$work/dry.out"
proof --dry-run >"$out" 2>&1
check "the dry run answers 0" test "$?" = 0
check "the dry run says it runs nothing" has "$out" "runs nothing"
check "the dry run starts no session" test ! -s "$work/home/.standin/calls"
check "the dry run makes no private folder" test ! -e "$work/p"
check "the dry run makes no results" test ! -e "$work/results"
check "the dry run shows an exec run, notify given by -c after the flags" has "$out" \
  "exec --json --ephemeral --skip-git-repo-check --sandbox read-only -c 'history.persistence=\"none\"' -c check_for_update_on_startup=false -c 'notify=[\"$work/p/bin/notify\",\"$work/p/l.sock\",\"exec-01\"]' 'This is a test run"
check "the dry run shows the control runs without notify" has "$out" \
  "exec --json --ephemeral --skip-git-repo-check --sandbox read-only -c 'history.persistence=\"none\"' -c check_for_update_on_startup=false 'This is a test run"
check "the dry run shows the TUI runs under herdr-core" has "$out" "--no-daemon --sandbox read-only --ask-for-approval on-request"
check "the dry run shows the wait for an approval" has "$out" "herdr-wait-01"
check "the dry run never passes what persists trust or lifts the sandbox" lacks "$out" "--trust"
check "nor --dangerously-bypass-approvals-and-sandbox" lacks "$out" "--dangerously"

echo "# off a Mac, only a marked stand-in"
fresh
mkdir -p "$work/fakebin"
printf '#!/bin/sh\necho called >>"%s"\n' "$work/fake-called" >"$work/fakebin/codex"
chmod +x "$work/fakebin/codex"
env HOME="$work/home" CODEX_PROOF_PRIVATE="$work/p" CODEX_PROOF_RESULTS="$work/results" PATH="$work/fakebin:$PATH" \
  CODEX_PROOF_CODEX="" "${run_sh[@]}" --no-herdr >"$work/refused.out" 2>&1
check "with codex on PATH and no stand-in it refuses with 69" test "$?" = 69
check "and runs no codex" test ! -e "$work/fake-called"
check "and makes no private folder" test ! -e "$work/p"
env HOME="$work/home" CODEX_PROOF_PRIVATE="$work/p" CODEX_PROOF_CODEX="$work/fakebin/codex" \
  "${run_sh[@]}" --no-herdr >"$work/refused.out" 2>&1
check "an unmarked CODEX_PROOF_CODEX is refused with 69" test "$?" = 69
check "and is not run" test ! -e "$work/fake-called"
"${run_sh[@]}" --runs many >/dev/null 2>&1
check "a usage error answers 64" test "$?" = 64

echo "# a full run, herdr-core included"
fresh
runtimes_before="$(runtimes)"
proof --runs 3 --control 1 --stopped 1 --sigint 1 --api-error 1 --herdr-turns 1 --herdr-waits 1 >"$work/full.out" 2>&1
status=$?
check "the run answers 0" test "$status" = 0
[ "$status" = 0 ] || tail -20 "$work/full.out"
results="$(latest)"
check "the private folder has mode 700" test "$(mode_of "$work/p")" = 700
check "runs.jsonl holds the ten runs" test "$(count "$results/runs.jsonl" '"run":')" = 10
check "three exec runs given notify, the listener on" test "$(count "$results/runs.jsonl" '"scenario":"exec","host":"exec","listener":"on","notify":true,"exit":0')" = 3
check "each brought exactly one notify of a completed turn" test "$(count "$results/events.jsonl" '"kind":"notify","run":"exec-0')" = 3
check "named agent-turn-complete, by codex_exec" test "$(count "$results/events.jsonl" '"type":"agent-turn-complete","client":"codex_exec"')" = 3
check "the control run brought none, but its thread was seen" test "$(count "$results/events.jsonl" '"run":"control-01"')" = 1
check "the stopped run reached no listener, and exited 0" has "$results/runs.jsonl" '"scenario":"stopped","host":"exec","listener":"stopped","notify":true,"exit":0'
check "the sigint run was ended by the harness's SIGINT, with no notify" has "$results/runs.jsonl" '"ended_by":"SIGINT from the harness'
check "nor did the sigint and api-error runs bring one" test "$(count "$results/events.jsonl" '"kind":"notify","run":"sigint-01"')$(count "$results/events.jsonl" '"kind":"notify","run":"api-error-01"')" = 00
check "the fields are recorded by name, type and size" has "$results/events.jsonl" '{"name":"last-assistant-message","type":"string","size":'
check "exec's turn.completed was read, with its time" test "$(count "$results/exec-events.jsonl" '"type":"turn.completed"')" = 5
check "the TUI turn under herdr-core brought one notify, by codex-tui" test "$(grep -F '"kind":"notify","run":"herdr-turn-01"' "$results/events.jsonl" | grep -cF '"type":"agent-turn-complete","client":"codex-tui"')" = 1
check "herdr-core kept its state: working, then done" has "$results/herdr.jsonl" '"run":"herdr-turn-01","t":'
check "and done" test "$(grep -F '"run":"herdr-turn-01"' "$results/herdr.jsonl" | grep -cF '"status":"done"')" -ge 1
check "the wait for an approval showed as blocked, kind permission" has "$results/herdr.jsonl" '"status":"blocked","status_kind":"permission","app":"codex"'
check "the status's title and message reached herdr-core, and were kept by size only" has "$results/herdr.jsonl" '"title_bytes":19,"msg_bytes":1'
check "a record whose id the source does not name is kept as (other)" has "$results/herdr.jsonl" '"records":[{"id":"(other)","status":"working","kind":null}]'
check "and brought no notify" test "$(count "$results/events.jsonl" '"run":"herdr-wait-01"')" = 0
check "the herdr-core release was checked before it ran" has "$results/herdr-install.json" '"check": "executable checksum"'
check "Codex's home was hashed five times" test "$(count "$results/codex-home.jsonl" '"kind":"snapshot"')" = 5
check "the records Codex keeps are named, ids and dates masked" has "$results/codex-home.jsonl" '"name":"sessions/…/*.jsonl"'
check "the person's own notify is named by its program only" has "$results/own-notify.json" '"program":"their-notify.sh"'
check "report.md was written, with its thresholds" has "$results/report.md" "## Thresholds"
for threshold in T2 T3 T4 T6 T7 T8 T9 T10 T11; do
  check "the report finds $threshold met" verdict "$results/report.md" "$threshold" met
done
check "and T1 not met, with fewer than 10 runs" verdict "$results/report.md" T1 "not met"
check "the report says nothing reported the wait but herdr-core" has "$results/report.md" "notify reported the wait in 0 of 1 runs; herdr-core's terminal state showed it in 1 of 1"
check "nothing written holds a value from a session" keeps_no_values "$results"
check "the self-test ran its six cases" test "$(count "$results/selftest.jsonl" '"case":')" = 120
check "every session was started as specified" calls_are_sessions_as_specified
check "the person's setting is as it was" has "$work/home/.codex/config.toml" 'model = "CANARY-SETTING"'
check "the prompts stayed out of the history (history.persistence)" test ! -e "$work/home/.codex/history.jsonl"
check "exec kept no session file (--ephemeral); the three TUI sessions did" test "$(find "$work/home/.codex/sessions" -type f | wc -l | tr -d ' ')" = 3
check "the scratch folder is no git repository" test ! -e "$work/p/scratch/.git"
check "the listener is gone, and its socket" test ! -e "$work/p/l.sock"
check "the scratch core is stopped, its runtime folder gone" test "$(runtimes)" = "$runtimes_before"
check "no process of the run is left" no_process_left
check "the home folder holds only Codex's home and the stand-in's" test "$(cd "$work/home" && find . -mindepth 1 -maxdepth 1 | sort | tr '\n' ' ')" = "./.codex ./.standin "

echo "# what the check of values finds, in copies of the full run's results"
plant "$results" codex-home.jsonl "{\"name\":\"sessions/$fixture_day/rollout-$fixture_time-0199a1b2-c3d4-4e5f-8a9b-0c1d2e3f4a5b.jsonl\"}"
check "a session file's name, its day and time in it, is found" finds_the_value
plant "$results" meta.json "{\"began\":\"$fixture_time\"}"
check "its time alone is found" finds_the_value
plant "$results" report.md "| Kept | sessions/$fixture_day |"
check "its day alone is found" finds_the_value
plant "$results" events.jsonl '{"last-assistant-message":"CANARY-REPLY: the folder holds one entry."}'
check "a canary is found" finds_the_value
plant "$results" runs.jsonl "{\"cwd\":\"$work/p/scratch\"}"
check "the private folder is found" finds_the_value
plant "$results" own-notify.json '{"program":"/home/someone/bin/their-notify.sh"}'
check "the folder of the person's notify program is found" finds_the_value
# The run's start as meta.json and report.md record it, at every hour of the day the check
# failed and of today: never taken for a value from a session.
found_at=""
days="2026-12-27"
[ "$(date -u +%Y-%m-%d)" = 2026-12-27 ] || days="$days $(date -u +%Y-%m-%d)"
for day in $days; do
  for hour in 00 01 02 03 04 05 06 07 08 09 10 11 12 13 14 15 16 17 18 19 20 21 22 23; do
    plant "$results" meta.json "{\"started\":\"${day}T$hour:30:00Z\"}"
    printf '| Started (UTC) | %sT%s:30:00Z |\n' "$day" "$hour" >>"$planted/report.md"
    keeps_no_values "$planted" >/dev/null || found_at="$found_at ${day}T$hour"
  done
done
check "the run's own start, at any hour, is no value from a session" test -z "$found_at"
[ -z "$found_at" ] || echo "    taken for one at:$found_at"

echo "# a setting that changes is found"
fresh
touch "$work/home/.standin/touch-config"
proof --runs 1 --control 0 --stopped 0 --sigint 0 --api-error 0 --no-herdr >"$work/touch.out" 2>&1
check "the run answers 0" test "$?" = 0
results="$(latest)"
check "the report finds T7 not met" verdict "$results/report.md" T7 "not met"
check "and names the file" has "$results/report.md" "changed: config.toml changed"
check "it keeps no value either" keeps_no_values "$results"

echo "# SIGTERM to the harness"
fresh
touch "$work/home/.standin/slow"
# exec, so that the pid is run.sh's own and not a subshell's.
(exec env "${proof_env[@]}" "${run_sh[@]}" --runs 1 --control 0 --stopped 0 --sigint 0 --api-error 0 --no-herdr \
  >"$work/term.out" 2>&1) &
harness=$!
started+=("$harness")
if wait_for 60 test -s "$work/p/session.pid"; then
  session="$(cat "$work/p/session.pid")"
  sleep 0.5
  kill -TERM "$harness"
  wait "$harness"
  check "the harness answers 143" test "$?" = 143
  check "the session it ran is gone" wait_for 10 sh -c "! kill -0 $session 2>/dev/null"
  results="$(latest)"
  check "it still wrote the report" test -s "$results/report.md"
  check "meta.json says it stopped early" has "$results/meta.json" '"stopped_early":"stopped by a signal (exit 143)"'
  check "it hashed Codex's home after the session ended" has "$results/codex-home.jsonl" '"label":"after"'
  check "the run was recorded, ended by the signal" has "$results/runs.jsonl" '"run":"exec-01"'
  check "the listener's socket is gone" test ! -e "$work/p/l.sock"
else
  not_ok "the slow session never started"
  kill -TERM "$harness" 2>/dev/null
fi

echo
if [ "$failures" = 0 ]; then
  echo "codex-proof test: all passed"
else
  echo "codex-proof test: $failures failed"
fi
[ "$failures" = 0 ]
