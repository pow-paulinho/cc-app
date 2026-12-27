#!/usr/bin/env bash
# The test of tools/hooks-proof/run.sh, on Linux (CC-9). Claude Code is never run: every
# session is test/standin-claude.sh, which plays one with the documented hook inputs and
# debug-log lines, canaries planted in both. The hook, the listener and the analyser are the
# real ones.
#
# It checks that the dry run runs nothing; that off a Mac run.sh refuses any claude but a
# marked stand-in, even with one on PATH; that a full run of automated sessions starts each
# as `claude --settings <its own throwaway file> … "<fixed prompt>"` in the scratch
# repository, never with --bare, writes runs.jsonl, events.jsonl, hooks-debug.jsonl and
# report.md, records the hooks each kind of run brings, and keeps no value: no canary,
# session id or path, in anything it wrote; that it leaves the home folder as it found it;
# that an owner's run is ended by the marker's SIGTERM and its marks are paired; and that
# SIGTERM to run.sh ends the session it runs and still writes the report.
#
#   tools/hooks-proof/test.sh
#
# HOOKS_PROOF_TEST_BASH names a bash to run run.sh with in place of its own #!: macOS's
# bash is 3.2, and a bash 3.2 here checks that run.sh asks no more of it.
set -uo pipefail

here="$(cd "$(dirname "$0")" && pwd -P)"
work="$(mktemp -d "${TMPDIR:-/tmp}/hooks-proof-test.XXXXXX")" && work="$(cd "$work" && pwd -P)"
case "$work" in
  */hooks-proof-test.*) ;;
  *)
    echo "hooks-proof test: could not make a folder of its own" >&2
    exit 1
    ;;
esac
bun="${HOOKS_PROOF_BUN:-$(command -v bun 2>/dev/null || echo /root/.bun/bin/bun)}"
standin="$here/test/standin-claude.sh"
failures=0

# What this test started in the background, by pid, to end should a check leave it running.
# run.sh ends its own sessions and listener; nothing else is ever signalled.
started=()
cleanup() {
  local pid
  for pid in ${started[@]+"${started[@]}"}; do kill -TERM "$pid" 2>/dev/null; done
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

# Each case has a fresh private folder, results and home.
fresh() {
  rm -rf "${work:?}/p" "${work:?}/results" "${work:?}/home" "${work:?}/state"
  mkdir -p "$work/home" "$work/state"
  : >"$work/state/calls"
}

# run.sh with the stand-in, in a home of its own. Bun keeps a cache of what it compiles in the
# home folder; it is turned off here so that the home check sees only what run.sh writes.
proof_env=(
  HOME="$work/home" HOOKS_PROOF_PRIVATE="$work/p" HOOKS_PROOF_RESULTS="$work/results"
  HOOKS_PROOF_CLAUDE="$standin" HOOKS_PROOF_BUN="$bun" HOOKS_PROOF_SIGINT_AFTER=2 HOOKS_PROOF_RUN_LIMIT=30
  BUN_RUNTIME_TRANSPILER_CACHE_PATH=0
  STANDIN_LOG="$work/state/calls" STANDIN_STATE="$work/state" STANDIN_PAYLOADS="$here/test/payloads.json"
)
test_bash="${HOOKS_PROOF_TEST_BASH:-}"
run_sh=(${test_bash:+"$test_bash"} "$here/run.sh")
proof() { env "${proof_env[@]}" "${run_sh[@]}" "$@"; }

latest() { cat "$work/results/latest"; }

# Nothing a session's hooks carried, in anything the run wrote: no canary, no session id,
# no cwd. harness.log names the private folder as its own setting, so the paths are looked
# for in the rest.
keeps_no_values() {
  local results="$1" file
  if grep -rlE 'CANARY|standin-CANARY' "$results" >/dev/null; then
    grep -rlE 'CANARY' "$results" | sed 's/^/    holds a value: /'
    return 1
  fi
  for file in events.jsonl marks.jsonl hooks-debug.jsonl report.md listener.log runs.jsonl; do
    [ -f "$results/$file" ] || continue
    if grep -qF -e "$work/p/scratch" -e "$work/state" -e "cc-hooks-proof\"" -e "someone" "$results/$file"; then
      echo "    $file holds a path or a branch"
      return 1
    fi
  done
  return 0
}

calls_are_sessions_as_specified() {
  # Every call but --version: --settings <private>/settings/<run>.json first, the prompt
  # last, never --bare, and -p only for the automated scenarios.
  "$bun" -e '
    const [calls, privateFolder] = process.argv.slice(1);
    const lines = require("fs").readFileSync(calls, "utf8").split("\n").filter(Boolean).map(JSON.parse);
    let bad = 0;
    for (const argv of lines) {
      if (argv[0] === "--version") continue;
      const ok = argv[0] === "--settings" && argv[1].startsWith(privateFolder + "/settings/") && argv[1].endsWith(".json")
        && argv[2] === "--debug-file" && !argv.includes("--bare") && !argv.at(-1).startsWith("-");
      if (!ok) { bad++; console.log("    a call out of shape: " + JSON.stringify(argv.slice(0, 4))); }
    }
    process.exit(bad === 0 && lines.length > 0 ? 0 : 1);
  ' "$work/state/calls" "$work/p"
}

settings_are_throwaway_hooks_only() {
  "$bun" -e '
    const fs = require("fs");
    const folder = process.argv[1];
    const files = fs.readdirSync(folder);
    let bad = files.length === 0;
    for (const name of files) {
      const settings = JSON.parse(fs.readFileSync(folder + "/" + name, "utf8"));
      if (JSON.stringify(Object.keys(settings)) !== "[\"hooks\"]") bad = true;
      for (const [event, groups] of Object.entries(settings.hooks)) for (const group of groups) for (const hook of group.hooks) {
        if (hook.type !== "command" || !Array.isArray(hook.args) || hook.timeout !== 2) bad = true;
        if ((hook.async === true) !== (event !== "Interrupt")) bad = true;
        if (hook.args[2] !== name.replace(/\.json$/, "")) bad = true;
      }
    }
    process.exit(bad ? 1 : 0);
  ' "$work/p/settings"
}

mode_of() { stat -c '%a' "$1" 2>/dev/null || stat -f '%Lp' "$1"; }

send_mark() { # json
  "$bun" -e '
    const [path, line] = process.argv.slice(1);
    Bun.connect({ unix: path, socket: { open(s) { s.write(line + "\n"); s.end(); }, close() { process.exit(0); }, data() {}, error() { process.exit(1); } } })
      .catch(() => process.exit(1));
  ' "$work/p/l.sock" "$1"
}

now_ms() { "$bun" -e 'console.log(performance.timeOrigin + performance.now())'; }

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
check "the dry run starts no session" test ! -s "$work/state/calls"
check "the dry run makes no private folder" test ! -e "$work/p"
check "the dry run makes no results" test ! -e "$work/results"
check "the dry run shows each automated prompt after --settings" has "$out" "--settings $work/p/settings/auto-01.json --debug-file"
check "the dry run shows the owner's runs" has "$out" "owner-elicitation-01.json"
check "the dry run shows the settings file" has "$out" '"async": true'
check "the dry run never says --bare" lacks "$out" "--bare"

echo "# off a Mac, only a marked stand-in"
fresh
mkdir -p "$work/fakebin"
printf '#!/bin/sh\necho called >>"%s"\n' "$work/state/fake-called" >"$work/fakebin/claude"
chmod +x "$work/fakebin/claude"
env HOME="$work/home" HOOKS_PROOF_PRIVATE="$work/p" HOOKS_PROOF_RESULTS="$work/results" PATH="$work/fakebin:$PATH" \
  HOOKS_PROOF_CLAUDE="" "${run_sh[@]}" --no-interactive >"$work/refused.out" 2>&1
check "with claude on PATH and no stand-in it refuses with 69" test "$?" = 69
check "and runs no claude" test ! -e "$work/state/fake-called"
check "and makes no private folder" test ! -e "$work/p"
env HOME="$work/home" HOOKS_PROOF_PRIVATE="$work/p" HOOKS_PROOF_CLAUDE="$work/fakebin/claude" \
  "${run_sh[@]}" --no-interactive >"$work/refused.out" 2>&1
check "an unmarked HOOKS_PROOF_CLAUDE is refused with 69" test "$?" = 69
check "and is not run" test ! -e "$work/state/fake-called"
"${run_sh[@]}" --runs many >/dev/null 2>&1
check "a usage error answers 64" test "$?" = 64

echo "# automated runs"
fresh
proof --runs 3 --stopped 1 --api-error 1 --sigint 1 --no-interactive >"$work/auto.out" 2>&1
status=$?
check "the run answers 0" test "$status" = 0
[ "$status" = 0 ] || tail -20 "$work/auto.out"
results="$(latest)"
check "the private folder has mode 700" test "$(mode_of "$work/p")" = 700
check "runs.jsonl holds the six runs" test "$(count "$results/runs.jsonl" '"run":')" = 6
check "three auto runs with the listener on, driven by the harness" test "$(count "$results/runs.jsonl" '"scenario":"auto","driver":"automated","listener":"on"')" = 3
check "one run with the listener stopped" test "$(count "$results/runs.jsonl" '"scenario":"stopped","driver":"automated","listener":"stopped"')" = 1
check "the sigint run was ended by the harness's SIGINT" has "$results/runs.jsonl" '"ended_by":"SIGINT from the harness'
check "the sigint run's session brought Interrupt" test "$(count "$results/events.jsonl" '"run":"sigint-01","label":"Interrupt"')" = 1
check "the api-error run brought StopFailure" test "$(count "$results/events.jsonl" '"run":"api-error-01","label":"StopFailure"')" = 1
for label in SessionStart UserPromptSubmit PermissionRequest PostToolUse PostToolUseFailure Stop SessionEnd; do
  check "every auto run brought $label" test "$(count "$results/events.jsonl" "\"label\":\"$label\"" | tr -d ' ')" -ge 3
done
check "the stopped run reached no listener" test "$(count "$results/events.jsonl" '"run":"stopped-01"')" = 0
check "the stopped run's hooks are in its debug log all the same" has "$results/hooks-debug.jsonl" '"run":"stopped-01","t":'
check "git derived the scratch branch for the hooks" test "$(count "$results/events.jsonl" '"matches_scratch":true')" -ge 21
check "no receipt failed to derive it" test "$(count "$results/events.jsonl" '"derived":false')" = 0
check "the person's own hook is named, and only named" has "$results/hooks-debug.jsonl" '"name":"notify.sh"'
check "the plugin's hook is named by its plugin" has "$results/hooks-debug.jsonl" '"plugin":"formatter@market"'
check "nothing written holds a value from a session" keeps_no_values "$results"
check "the debug logs were deleted once read" test -z "$(ls -A "$work/p/debug")"
check "report.md was written, with its thresholds" has "$results/report.md" "## Thresholds"
check "the report lists who drove each run" has "$results/report.md" "the harness (-p)"
check "the report names the person's own hooks" has "$results/report.md" "notify.sh"
check "the self-test ran its five cases" test "$(count "$results/selftest.jsonl" '"case":')" = 100
check "every session was started as specified" calls_are_sessions_as_specified
check "every settings file is hooks only, exec form, async but Interrupt, timeout 2" settings_are_throwaway_hooks_only
check "the scratch folder is a git repository on its own branch" test "$(git -C "$work/p/scratch" symbolic-ref --short HEAD)" = cc-hooks-proof
check "the listener is gone, and its socket" test ! -e "$work/p/l.sock"
check "the home folder is as it was" test -z "$(ls -A "$work/home")"

echo "# an owner's run"
(
  wait_for 60 test -s "$work/p/session.pid" || exit 1
  # The stand-in's last hook before it waits for a signal, as a session waits for its person.
  wait_for 20 grep -qF '"run":"owner-permission-01","label":"Notification:idle_prompt"' "$results/events.jsonl" || exit 1
  t="$(now_ms)"
  for reaction in 200 250 300; do send_mark "{\"v\":1,\"kind\":\"mark\",\"what\":\"calibration\",\"run\":null,\"t_mark\":1,\"reaction_ms\":$reaction}"; done
  send_mark "{\"v\":1,\"kind\":\"mark\",\"what\":\"permission-shown\",\"run\":\"owner-permission-01\",\"t_mark\":$t}"
  send_mark "{\"v\":1,\"kind\":\"mark\",\"what\":\"end-signal\",\"run\":\"owner-permission-01\",\"t_mark\":$t,\"signal_sent\":true}"
  kill -TERM "$(cat "$work/p/session.pid")"
) &
marker=$!
started+=("$marker")
printf '\nq\n' | proof --only-interactive --results "$results" >"$work/owner.out" 2>&1
status=$?
wait "$marker"
check "the marker's stand-in reached the session" test "$?" = 0
check "the owner's run answers 0" test "$status" = 0
check "the owner's run is in runs.jsonl, driven by the owner" has "$results/runs.jsonl" '"run":"owner-permission-01","scenario":"permission","driver":"owner"'
check "it was ended by the marker's SIGTERM" has "$results/runs.jsonl" '"ended_by":"SIGTERM from the marker"'
check "q stopped the owner's runs after the first" test "$(count "$results/runs.jsonl" '"driver":"owner"')" = 1
check "its session ended with SessionEnd" has "$results/events.jsonl" '"run":"owner-permission-01","label":"SessionEnd"'
check "Notification idle_prompt came through its own group" has "$results/events.jsonl" '"run":"owner-permission-01","label":"Notification:idle_prompt"'
check "the report pairs the mark with PermissionRequest" has "$results/report.md" "| permission-shown (PermissionRequest) | 1 |"
check "the report has the reaction time" has "$results/report.md" "median reaction time, over 3 tries, is 250 ms"
check "the owner's runs keep no values either" keeps_no_values "$results"
check "the home folder is still as it was" test -z "$(ls -A "$work/home")"

echo "# SIGTERM to the harness"
fresh
# exec, so that the pid is run.sh's own and not a subshell's.
(exec env "${proof_env[@]}" STANDIN_SLOW=1 "${run_sh[@]}" --runs 1 --stopped 0 --api-error 0 --sigint 0 \
  --no-interactive >"$work/term.out" 2>&1) &
harness=$!
started+=("$harness")
if wait_for 60 test -s "$work/p/session.pid"; then
  session="$(cat "$work/p/session.pid")"
  kill -TERM "$harness"
  wait "$harness"
  check "the harness answers 143" test "$?" = 143
  check "the session it ran is gone" wait_for 10 sh -c "! kill -0 $session 2>/dev/null"
  results="$(latest)"
  check "it still wrote the report" test -s "$results/report.md"
  check "meta.json says it stopped early" has "$results/meta.json" '"stopped_early":"stopped by a signal (exit 143)"'
  check "the session's SessionEnd reached the listener before it stopped" has "$results/events.jsonl" '"label":"SessionEnd"'
  check "the listener's socket is gone" test ! -e "$work/p/l.sock"
else
  not_ok "the slow session never started"
  kill -TERM "$harness" 2>/dev/null
fi

echo
if [ "$failures" = 0 ]; then
  echo "hooks-proof test: all passed"
else
  echo "hooks-proof test: $failures failed"
fi
[ "$failures" = 0 ]
