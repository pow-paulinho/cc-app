#!/usr/bin/env bash
# The Codex notify proof, on the owner's Mac (CC-54). It finds out whether Codex sessions
# can tell a listener, over a Unix socket in a private folder, when a turn ends, through a
# notify program given only on the command line (-c notify=[…]), how fast, with what in
# the payload, and whether that leaves Codex's home (~/.codex) unchanged. It also runs
# Codex's TUI under a scratch herdr-core core, to see what herdr-core's terminal state
# adds, the wait for the person among it. No setting of anyone's is written. The method,
# the thresholds and the results are in docs/proofs/codex.md.
#
# From the repository root:
#
#   tools/codex-proof/run.sh           the whole proof, about 20 minutes, with nothing to do
#                                      but leave the Mac alone
#   tools/codex-proof/run.sh --dry-run every step, command and fixed prompt; nothing runs
#   tools/codex-proof/run.sh report [<results folder>]   writes report.md again
#   tools/codex-proof/run.sh clean     removes the private folder (scratch, logs, socket)
#
#   --runs N          codex exec runs given -c notify, with the listener on (20)
#   --control N       codex exec runs without notify, to compare Codex's home with (2)
#   --stopped N       codex exec runs given -c notify, with the listener stopped (2)
#   --sigint N        codex exec runs the harness interrupts with SIGINT during the turn (2)
#   --api-error N     codex exec runs with a model that does not exist (2)
#   --herdr-turns N   TUI runs under herdr-core that end a turn (3), after one without notify
#   --herdr-waits N   TUI runs under herdr-core that wait for an approval (2)
#   --no-herdr        no runs under herdr-core
#   --results <dir>   add to this results folder rather than start one
#
# Each codex exec session starts as `codex exec --json --ephemeral --skip-git-repo-check
# --sandbox read-only -c … "<fixed prompt>"` in the scratch folder, a plain folder in the
# private folder, outside any git repository and any CC-bound one. Each TUI session starts
# as `codex --no-daemon --sandbox read-only --ask-for-approval on-request -c …
# "<fixed prompt>"`, as a terminal of the scratch herdr-core core, in the same folder.
# notify is given only with -c, and every session also gets -c history.persistence="none",
# so that the fixed prompts stay out of the person's prompt history, and -c
# check_for_update_on_startup=false. Nothing here types into a session, answers a prompt or
# presses a key in one: the harness passes the first prompt, and ends a session with a
# signal (an exec run at its time limit or in the SIGINT runs; a TUI run with hc kill).
#
# What it writes:
#   <private>/ = $TMPDIR/cc-codex-proof-<uid>, mode 700: the socket l.sock, the notify
#     program bin/notify, the scratch folder scratch/, each exec session's stderr under
#     stderr/, and the scratch herdr-core core under herdr/. Nothing in it goes back to
#     anyone.
#   build/codex-proof/<UTC time>/, ignored by git, holding no value from any session:
#     report.md         what to send back: each threshold met or not, and every table
#     runs.jsonl        a run a line: scenario, host, notify given or not, listener, exit, time
#     events.jsonl      a notify a line, as the listener recorded it: names, sizes, times
#     exec-events.jsonl the event types codex exec printed, and when
#     herdr.jsonl       the terminal states herdr-core kept for each TUI run, and when
#     codex-home.jsonl  Codex's home before, between and after the runs: names and hashes
#     own-notify.json   whether the person's config.toml sets notify, its program's name only
#     selftest.jsonl    the notify program timed alone;  herdr-install.json  hc's checks
#     meta.json         versions;  harness.log, listener.log
#
# It needs: an Apple silicon Mac, Codex signed in (codex on PATH, or CODEX_PROOF_CODEX),
# bun 1.4.4, and for the herdr-core runs the network once, to fetch the pinned herdr-core
# (CC-8's pins.json; it is checked before it runs). It exits 0 when it ran to the end,
# whatever the thresholds say (the report says that), 64 on a usage error, 69 when
# something it needs is missing, 70 when a step of its own failed, and 129, 130 or 143 on
# SIGHUP, Ctrl-C or SIGTERM, after writing the report of what it has.
#
# On Linux it runs only as --dry-run, or against a stand-in codex for its own test
# (tools/codex-proof/test.sh): CODEX_PROOF_CODEX must name a file marked as one.
set -uo pipefail

here="$(cd "$(dirname "$0")" && pwd -P)"
repo="$(cd "$here/../.." && pwd -P)"

# The release whose source the document read.
MIN_VERSION="0.180.0"
BUN_PIN="1.4.4"
# Seconds before a run is ended; into its `sleep 30`, as exec reports the command started,
# before a sigint run gets its SIGINT (early enough that no command timeout of Codex's ends
# the sleep first); and that a wait for the person is held under herdr-core. The test
# shortens them.
RUN_LIMIT="${CODEX_PROOF_RUN_LIMIT:-240}"
SIGINT_AFTER="${CODEX_PROOF_SIGINT_AFTER:-3}"
HOLD="${CODEX_PROOF_HOLD:-20}"
STANDIN_MARK="codex-proof stand-in"
NO_SUCH_MODEL="cc-codex-proof-no-such-model"

usage() {
  sed -n '/^# From the repository root/,/^#   --results <dir>/p' "$0" | sed 's/^# \{0,1\}//'
}

command_name="proof"
dry_run=0
exec_runs=20
control_runs=2
stopped_runs=2
sigint_runs=2
api_error_runs=2
herdr_turns=3
herdr_waits=2
herdr=1
results=""
case "${1:-}" in
  report | clean)
    command_name="$1"
    shift
    ;;
esac
while [ "$#" -gt 0 ]; do
  case "$1" in
    --dry-run) dry_run=1 ;;
    --runs | --control | --stopped | --sigint | --api-error | --herdr-turns | --herdr-waits)
      if ! [[ "${2:-}" =~ ^[0-9]+$ ]]; then
        echo "codex-proof: $1 takes a number" >&2
        exit 64
      fi
      case "$1" in
        --runs) exec_runs="$2" ;;
        --control) control_runs="$2" ;;
        --stopped) stopped_runs="$2" ;;
        --sigint) sigint_runs="$2" ;;
        --api-error) api_error_runs="$2" ;;
        --herdr-turns) herdr_turns="$2" ;;
        --herdr-waits) herdr_waits="$2" ;;
      esac
      shift
      ;;
    --no-herdr) herdr=0 ;;
    --results)
      if [ -z "${2:-}" ]; then
        echo "codex-proof: --results takes a folder" >&2
        exit 64
      fi
      results="$2"
      shift
      ;;
    -h | --help)
      usage
      exit 0
      ;;
    *)
      if [ "$command_name" = "report" ] && [ -z "$results" ] && [ "${1#-}" = "$1" ]; then
        results="$1"
      else
        echo "codex-proof: unknown argument $1" >&2
        usage >&2
        exit 64
      fi
      ;;
  esac
  shift
done

tmp_base="${TMPDIR:-/tmp}"
tmp_base="${tmp_base%/}"
private="${CODEX_PROOF_PRIVATE:-$tmp_base/cc-codex-proof-$(id -u)}"
socket="$private/l.sock"
notify_bin="$private/bin/notify"
scratch="$private/scratch"
pidfile="$private/session.pid"
results_root="${CODEX_PROOF_RESULTS:-$repo/build/codex-proof}"
hc_cache="${CODEX_PROOF_HC_CACHE:-$repo/build/herdr-proof/cache}"
hc_archive="${CODEX_PROOF_HC_ARCHIVE:-}"
bun_bin="${CODEX_PROOF_BUN:-$(command -v bun 2>/dev/null || true)}"
codex_home="${CODEX_HOME:-$HOME/.codex}"

say() {
  printf 'codex-proof: %s\n' "$*"
  if [ -n "$results" ] && [ -d "$results" ]; then
    printf '%s %s\n' "$(date -u +%H:%M:%S)" "$*" >>"$results/harness.log"
  fi
}
fail() {
  printf 'codex-proof: %s\n' "$2" >&2
  exit "$1"
}

# The fixed prompts, a scenario each. None of them names this repository or anything of the
# owner's. The backquotes are the prompts' own, for Codex to read, and expand nothing.
# shellcheck disable=SC2016
prompt_for() {
  case "$1" in
    exec | control | stopped | herdr-control | herdr-turn)
      printf '%s' 'This is a test run for a notify harness. Run the shell command `ls`, and say in one short sentence how many entries it printed.'
      ;;
    api-error) printf '%s' 'Say hello in one word.' ;;
    sigint) printf '%s' 'Run the shell command `sleep 30`, then say done in one word.' ;;
    herdr-wait) printf '%s' 'Create a file named hello.txt that contains the word hello, then say done in one word.' ;;
  esac
}

# Whether a scenario's sessions are given the notify program.
gets_notify() {
  case "$1" in
    control | herdr-control) return 1 ;;
    *) return 0 ;;
  esac
}

# Codex's arguments for a scenario and run: the subcommand and flags, the -c overrides, and
# the prompt last.
args=()
codex_args() { # scenario run
  local overrides=(-c 'history.persistence="none"' -c 'check_for_update_on_startup=false')
  if gets_notify "$1"; then
    overrides+=(-c "notify=[\"$notify_bin\",\"$socket\",\"$2\"]")
  fi
  # The TUI's approvals go to the person, whatever reviewer their settings name, so that a
  # wait run waits for the person rather than for Codex's automatic reviewer.
  case "$1" in
    herdr-*) args=(--no-daemon --sandbox read-only --ask-for-approval on-request -c 'approvals_reviewer="user"' "${overrides[@]}") ;;
    *) args=(exec --json --ephemeral --skip-git-repo-check --sandbox read-only "${overrides[@]}") ;;
  esac
  [ "$1" != "api-error" ] || args+=(--model "$NO_SUCH_MODEL")
  args+=("$(prompt_for "$1")")
}

# The environment a TUI session is given on top of the scratch core's, which inherits
# nothing: the person's own home, so that Codex finds its sign-in and settings there, their
# shell, and a PATH with the folder codex is in.
tui_env=()
make_tui_env() {
  local folder="<the folder codex is in>"
  case "$codex_bin" in */*) folder="$(dirname "$codex_bin")" ;; esac
  tui_env=("HOME=$HOME" "SHELL=${SHELL:-/bin/zsh}" "PATH=$folder:/usr/bin:/bin:/usr/sbin:/sbin")
  [ -z "${CODEX_HOME:-}" ] || tui_env+=("CODEX_HOME=$CODEX_HOME")
}

# A JSON string from a value this script made: only these characters survive.
clean() {
  printf '%s' "$1" | tr -cd 'A-Za-z0-9 ._()/:+-'
}

# version_at_least <have> <want>: both dotted numbers.
version_at_least() {
  local have="$1" want="$2" h w i
  for i in 1 2 3; do
    h="$(printf '%s' "$have" | cut -d. -f"$i")"
    w="$(printf '%s' "$want" | cut -d. -f"$i")"
    h="${h%%[!0-9]*}"
    w="${w%%[!0-9]*}"
    h="${h:-0}"
    w="${w:-0}"
    [ "$h" -gt "$w" ] && return 0
    [ "$h" -lt "$w" ] && return 1
  done
  return 0
}

# Words as a shell reads them back: plain when they can be, else in single quotes.
quoted() {
  local word out="" q="'"
  for word in "$@"; do
    if [[ "$word" =~ ^[A-Za-z0-9_./:=@%+-]+$ ]]; then
      out="$out $word"
    else
      out="$out '${word//$q/$q\\$q$q}'"
    fi
  done
  printf '%s' "${out# }"
}

# ------------------------------------------------------------------------------------------
# The dry run.

dry_run() {
  local stamp="<UTC time>" scenario count
  codex_bin="${CODEX_PROOF_CODEX:-codex}"
  make_tui_env
  echo "codex-proof: dry run: this lists every step and runs nothing."
  echo
  echo "Private folder (mode 700): $private"
  echo "Results: ${results:-$results_root/$stamp}"
  echo "Codex's home, hashed and never written: $codex_home"
  echo
  echo "1. Preflight: an Apple silicon Mac not under Rosetta; codex and bun $BUN_PIN on PATH;"
  echo "   Codex's version, read with: $(quoted "$codex_bin" --version) ($MIN_VERSION is the source the"
  echo "   document read); and how many other Codex processes run, since their writes would show."
  echo "   The private folder is made with mode 700, outside any git repository, and refused if it"
  echo "   is a link, another user's or open to others; the socket path must fit in 100 bytes."
  echo "2. Build the notify program: $(quoted bun build "$here/notify.ts" --compile --no-compile-autoload-dotenv --no-compile-autoload-bunfig --outfile "$notify_bin")"
  echo "3. Time it alone, 20 tries a case: $(quoted bun "$here/selftest.ts" --notify "$notify_bin" --folder "$private" --tries 20 --out "<results>/selftest.jsonl")"
  echo "4. Read whether the person's config.toml sets notify, read-only: $(quoted bun "$here/codex-home.ts" own-notify --home "$codex_home")"
  echo "5. Hash Codex's home before any session: $(quoted bun "$here/codex-home.ts" snapshot --home "$codex_home" --label before)"
  echo "   and again after each set of runs below (after-control, after-exec, after-herdr-control, after)."
  echo "6. The scratch folder: $scratch, a plain folder (not a git repository, so that the TUI"
  echo "   asks no trust question), emptied before each run."
  echo "7. Start the listener: $(quoted bun "$here/listener.ts" --socket "$socket" --out "<results>" --scratch "$scratch")"
  echo
  echo "8. codex exec runs, in the scratch folder, through the session runner, which keeps only the"
  echo "   event types exec prints ($(quoted bun "$here/session.ts" --run "<run>" --out "<results>" --socket "$socket" --pidfile "$pidfile" --stderr "$private/stderr/<run>.log" -- …)),"
  echo "   stdin from /dev/null, ended with SIGINT, then SIGTERM, then SIGKILL if still running after $RUN_LIMIT s:"
  for scenario in control exec stopped sigint api-error; do
    case "$scenario" in
      control) count="$control_runs" && echo "   $count × control, no notify, the listener on; then hash Codex's home (after-control):" ;;
      exec) count="$exec_runs" && echo "   $count × exec, the listener on:" ;;
      stopped) count="$stopped_runs" && echo "   $count × stopped, the listener stopped first:" ;;
      sigint) count="$sigint_runs" && echo "   $count × sigint, the listener on, SIGINT from the harness $SIGINT_AFTER s after exec reports the command started:" ;;
      api-error) count="$api_error_runs" && echo "   $count × api-error, the listener on:" ;;
    esac
    [ "$count" -gt 0 ] || continue
    codex_args "$scenario" "$scenario-01"
    echo "     $(quoted "$codex_bin" "${args[@]}")"
  done
  echo "   then hash Codex's home (after-exec)."
  echo
  if [ "$herdr" = 1 ]; then
    echo "9. herdr-core: install and check the pinned hc (CC-8's pins.json) into $hc_cache, and start a"
    echo "   scratch core under $private/herdr: $(quoted bun "$here/herdr.ts" start --private "$private" --results "<results>" --cache "$hc_cache")"
    echo "   Each TUI run is a terminal of that core, read with hc get every 150 ms, and ended with hc kill:"
    echo "     $(quoted bun "$here/herdr.ts" run --private "$private" --results "<results>" --run "<run>" --scenario "<scenario>" --scratch "$scratch" --limit "$RUN_LIMIT" --hold "$HOLD" --codex-version "<version>" -- /usr/bin/env "${tui_env[@]}" "$codex_bin" …)"
    for scenario in herdr-control herdr-turn herdr-wait; do
      case "$scenario" in
        herdr-control) count=1 && echo "   1 × herdr-control, no notify, until the turn ends; then hash Codex's home (after-herdr-control):" ;;
        herdr-turn) count="$herdr_turns" && echo "   $count × herdr-turn, until the turn ends, and 3 s more:" ;;
        herdr-wait) count="$herdr_waits" && echo "   $count × herdr-wait, until Codex waits for an approval, then $HOLD s more:" ;;
      esac
      [ "$count" -gt 0 ] || continue
      codex_args "$scenario" "$scenario-01"
      echo "     $(quoted "$codex_bin" "${args[@]}")"
    done
    echo "   then stop the scratch core: $(quoted bun "$here/herdr.ts" stop --private "$private")"
    echo
  fi
  echo "10. Hash Codex's home after the last session (after), stop the listener, and write"
  echo "    <results>/report.md: $(quoted bun "$here/analyze.ts" report --results "<results>")"
  echo
  echo "Codex appends one argument to the notify program's: the payload, as JSON. The program"
  echo "sends the listener its field names, types and sizes; never a value."
}

# ------------------------------------------------------------------------------------------
# The steps.

codex_bin=""
codex_version=""
codex_processes="0"
listener_pid=""
wrapper_pid=""
session_pid=""
herdr_pid=""
herdr_started=0
herdr_note="not run"
stopped_early=""

preflight() {
  local system arch translated
  system="$(uname -s)"
  arch="$(uname -m)"
  if [ "$system" = "Darwin" ]; then
    [ "$arch" = "arm64" ] || fail 69 "this is an Apple silicon proof, and this shell is $arch"
    translated="$(sysctl -n sysctl.proc_translated 2>/dev/null || echo 0)"
    [ "$translated" != "1" ] || fail 69 "this shell runs under Rosetta: open an arm64 terminal"
    codex_bin="${CODEX_PROOF_CODEX:-$(command -v codex 2>/dev/null || true)}"
  else
    # Off a Mac, only the stand-in of this script's test is ever run.
    if [ -z "${CODEX_PROOF_CODEX:-}" ] || ! grep -qF "$STANDIN_MARK" "$CODEX_PROOF_CODEX" 2>/dev/null; then
      fail 69 "this runs Codex sessions on the owner's Mac only; here, try --dry-run"
    fi
    codex_bin="$CODEX_PROOF_CODEX"
  fi
  if [ -z "$codex_bin" ] || [ ! -x "$codex_bin" ]; then
    fail 69 "codex is not on PATH (install Codex, or set CODEX_PROOF_CODEX)"
  fi
  case "$codex_bin" in
    /*) ;;
    *) codex_bin="$(cd "$(dirname "$codex_bin")" && pwd -P)/$(basename "$codex_bin")" ;;
  esac
  if [ -z "$bun_bin" ] || [ ! -x "$bun_bin" ]; then
    fail 69 "bun is not on PATH: curl -fsSL https://bun.sh/install | bash -s bun-v$BUN_PIN"
  fi

  codex_version="$("$codex_bin" --version 2>/dev/null </dev/null | head -n 1)"
  codex_version="$(clean "${codex_version##* }")"
  [ -n "$codex_version" ] || fail 69 "codex --version did not answer: is Codex installed?"
  if ! version_at_least "$codex_version" "$MIN_VERSION"; then
    say "Codex $codex_version is older than $MIN_VERSION, the release whose source docs/proofs/codex.md read; the run goes on and the report shows what came"
  fi
  local bun_version
  bun_version="$("$bun_bin" --version 2>/dev/null)"
  [ "$bun_version" = "$BUN_PIN" ] || say "bun is $bun_version, and the repository pins $BUN_PIN; the run goes on"
  # Other Codex processes, the app's included, may write to Codex's home while the proof
  # runs: their writes would show in the comparison, so they are counted and named.
  codex_processes="$(ps -Ao comm= 2>/dev/null | awk -F/ '{print $NF}' | grep -ciE '^codex' || true)"
  codex_processes="${codex_processes:-0}"
  if [ "$codex_processes" != 0 ]; then
    say "$codex_processes other Codex processes are running: what they write to $codex_home will show in the comparison; quit them for a clean one"
  fi
}

make_private() {
  local problem
  case "$private" in
    *[!A-Za-z0-9._/+-]*) fail 69 "the private folder's path holds characters -c notify=[…] would have to escape: set CODEX_PROOF_PRIVATE to a plain path" ;;
  esac
  if [ ! -e "$private" ]; then
    (umask 077 && mkdir -p "$private") || fail 70 "could not make $private"
    chmod 700 "$private"
  fi
  problem="$("$bun_bin" "$here/folder.ts" "$private")" || fail 69 "the private folder is not fit: $problem (remove it, or set CODEX_PROOF_PRIVATE)"
  if command -v git >/dev/null 2>&1 && git -C "$private" rev-parse --show-toplevel >/dev/null 2>&1; then
    fail 69 "$private is inside a git repository: set CODEX_PROOF_PRIVATE to a folder outside one"
  fi
  local dir="$private"
  while [ -n "$dir" ] && [ "$dir" != "/" ]; do
    [ ! -f "$dir/.zones/board.json" ] || fail 69 "$private is inside a CC-bound repository ($dir)"
    [ ! -e "$dir/.git" ] || [ "$dir" = "$private" ] || fail 69 "$private is inside a git repository ($dir)"
    dir="$(dirname "$dir")"
  done
  [ "${#socket}" -le 100 ] || fail 69 "the socket path is ${#socket} bytes, and macOS takes 104 at most: set CODEX_PROOF_PRIVATE to a shorter folder"
  mkdir -p "$private/bin" "$private/stderr" || fail 70 "could not fill $private"
}

make_scratch() {
  if ! { mkdir -p "$scratch" && printf 'A scratch folder for the Codex notify proof (CC-54).\n' >"$scratch/README.txt"; }; then
    fail 70 "could not make the scratch folder $scratch"
  fi
}

reset_scratch() {
  if ! (cd "$scratch" && find . -mindepth 1 -maxdepth 1 ! -name README.txt -exec rm -rf {} +); then
    fail 70 "could not empty $scratch"
  fi
}

snapshot() { # label
  "$bun_bin" "$here/codex-home.ts" snapshot --home "$codex_home" --label "$1" >>"$results/codex-home.jsonl" ||
    say "could not read Codex's home for the snapshot $1"
}

# The listener gets a process group of its own (set -m for the one start), so that a Ctrl-C
# in this terminal reaches only the harness, which then stops it itself.
start_listener() {
  rm -f "$socket"
  set -m
  "$bun_bin" "$here/listener.ts" --socket "$socket" --out "$results" --scratch "$scratch" \
    >>"$results/listener.log" 2>&1 </dev/null &
  listener_pid=$!
  set +m
  local waited=0
  while [ ! -S "$socket" ]; do
    kill -0 "$listener_pid" 2>/dev/null || fail 70 "the listener did not start: see $results/listener.log"
    [ "$waited" -lt 100 ] || fail 70 "the listener did not open its socket: see $results/listener.log"
    sleep 0.1
    waited=$((waited + 1))
  done
}

stop_listener() {
  if [ -n "$listener_pid" ]; then
    kill -TERM "$listener_pid" 2>/dev/null
    wait "$listener_pid" 2>/dev/null
    listener_pid=""
  fi
  rm -f "$socket"
}

next_number() { # scenario: one more than the runs of it already in the results
  local have=0
  [ ! -f "$results/runs.jsonl" ] || have="$(grep -c "\"scenario\":\"$1\"" "$results/runs.jsonl")"
  printf '%02d' $((have + 1))
}

receipts_of() { # run
  if [ -f "$results/events.jsonl" ]; then grep -c "\"kind\":\"notify\",\"run\":\"$1\"" "$results/events.jsonl"; else echo 0; fi
}

# The exec run in progress, for record_run and on_signal.
current_run="" current_scenario="" current_listener="" current_began=0

record_run() { # exit ended_by
  local notify=false stderr_bytes seconds
  ! gets_notify "$current_scenario" || notify=true
  stderr_bytes="$(wc -c <"$private/stderr/$current_run.log" 2>/dev/null | tr -d ' ')"
  seconds=$(($(date +%s) - current_began))
  printf '{"run":"%s","scenario":"%s","host":"exec","listener":"%s","notify":%s,"exit":%s,"seconds":%s,"ended_by":"%s","codex_version":"%s","stderr_bytes":%s}\n' \
    "$current_run" "$current_scenario" "$current_listener" "$notify" "$1" "$seconds" "$(clean "$2")" "$codex_version" "${stderr_bytes:-0}" \
    >>"$results/runs.jsonl"
  say "$current_run: exit $1 after $seconds s, ended by $2; the listener has $(receipts_of "$current_run") notify of it"
  current_run=""
}

run_exec() { # scenario listener
  local scenario="$1" listener="$2" run elapsed status stage=0 stage_at=0 ended_by="itself" sent=0 command_at=""
  run="$scenario-$(next_number "$scenario")"
  reset_scratch
  rm -f "$pidfile"
  codex_args "$scenario" "$run"
  current_run="$run" current_scenario="$scenario" current_listener="$listener" current_began="$(date +%s)"
  # Job control for this one start, so the session gets its own process group and does not
  # inherit the SIGINT that a script's background jobs otherwise ignore.
  set -m
  (cd "$scratch" && exec "$bun_bin" "$here/session.ts" --run "$run" --out "$results" --socket "$socket" \
    --pidfile "$pidfile" --stderr "$private/stderr/$run.log" -- "$codex_bin" "${args[@]}") \
    </dev/null >>"$results/harness.log" 2>&1 &
  wrapper_pid=$!
  set +m
  while kill -0 "$wrapper_pid" 2>/dev/null; do
    session_pid="$(cat "$pidfile" 2>/dev/null || true)"
    elapsed=$(($(date +%s) - current_began))
    if [ -n "$session_pid" ]; then
      # A sigint run is interrupted during its command, timed from the event the session
      # runner recorded when exec reported the command started.
      if [ "$scenario" = "sigint" ] && [ "$sent" = 0 ] && [ -z "$command_at" ] &&
        grep -qE "\"run\":\"$run\",\"n\":[0-9]+,\"type\":\"item\.started\",\"item\":\"command_execution\"" "$results/exec-events.jsonl" 2>/dev/null; then
        command_at="$elapsed"
      fi
      if [ -n "$command_at" ] && [ "$sent" = 0 ] && [ "$elapsed" -ge $((command_at + SIGINT_AFTER)) ]; then
        kill -INT "$session_pid" 2>/dev/null
        sent=1 stage=1 stage_at="$elapsed"
        ended_by="SIGINT from the harness ${SIGINT_AFTER} s into the command, at ${elapsed} s"
      fi
      if [ "$stage" = 0 ] && [ "$elapsed" -ge "$RUN_LIMIT" ]; then
        kill -INT "$session_pid" 2>/dev/null
        stage=1 stage_at="$elapsed" ended_by="SIGINT at the time limit"
      elif [ "$stage" = 1 ] && [ "$elapsed" -ge $((stage_at + 15)) ]; then
        kill -TERM "$session_pid" 2>/dev/null
        stage=2 stage_at="$elapsed" ended_by="$ended_by then SIGTERM 15 s later"
      elif [ "$stage" = 2 ] && [ "$elapsed" -ge $((stage_at + 15)) ]; then
        kill -KILL "$session_pid" 2>/dev/null
        stage=3 ended_by="$ended_by then SIGKILL 15 s later"
      fi
    fi
    sleep 0.2
  done
  wait "$wrapper_pid"
  status=$?
  wrapper_pid="" session_pid=""
  rm -f "$pidfile"
  record_run "$status" "$ended_by"
}

start_herdr() {
  local archive=()
  [ -z "$hc_archive" ] || archive=(--archive "$hc_archive")
  if "$bun_bin" "$here/herdr.ts" start --private "$private" --results "$results" --cache "$hc_cache" ${archive[@]+"${archive[@]}"} \
    </dev/null >>"$results/harness.log" 2>&1; then
    herdr_started=1
    herdr_note="run"
    return 0
  fi
  herdr_note="not run: herdr-core could not be installed or started (see harness.log)"
  say "herdr-core could not be installed or started (see $results/harness.log); the runs under it are left out"
  return 1
}

stop_herdr() {
  [ "$herdr_started" = 1 ] || return 0
  "$bun_bin" "$here/herdr.ts" stop --private "$private" </dev/null >>"$results/harness.log" 2>&1 ||
    say "could not stop the scratch herdr-core core: run tools/codex-proof/run.sh clean"
  herdr_started=0
}

run_herdr() { # scenario
  local scenario="$1" run status
  run="$scenario-$(next_number "$scenario")"
  reset_scratch
  codex_args "$scenario" "$run"
  # In the background, and waited for, so that a signal to the harness is handled at once.
  set -m
  "$bun_bin" "$here/herdr.ts" run --private "$private" --results "$results" --run "$run" --scenario "$scenario" \
    --scratch "$scratch" --limit "$RUN_LIMIT" --hold "$HOLD" --codex-version "$codex_version" \
    -- /usr/bin/env "${tui_env[@]}" "$codex_bin" "${args[@]}" </dev/null >>"$results/harness.log" 2>&1 &
  herdr_pid=$!
  set +m
  wait "$herdr_pid"
  status=$?
  herdr_pid=""
  [ "$status" = 0 ] || say "the herdr-core runner failed on $run (exit $status): see $results/harness.log"
  say "$run: $(grep -F "herdr: $run:" "$results/harness.log" | tail -n 1 | sed "s/^herdr: $run: //"); the listener has $(receipts_of "$run") notify of it"
}

write_meta() {
  # The folder's name as the person knows it, never its path.
  # shellcheck disable=SC2088
  local macos commit home_name="~/.codex"
  if [ "$(uname -s)" = "Darwin" ]; then macos="$(sw_vers -productVersion 2>/dev/null)"; else macos="not macOS: $(uname -s)"; fi
  commit="$(git -C "$repo" rev-parse --short HEAD 2>/dev/null || echo unknown)"
  [ -z "${CODEX_HOME:-}" ] || home_name="CODEX_HOME"
  printf '{"commit":"%s","started":"%s","macos":"%s","codex_version":"%s","bun":"%s","codex_home":"%s","codex_processes":"%s","herdr":"%s","stopped_early":"%s"}\n' \
    "$(clean "$commit")" "$(clean "$1")" "$(clean "$macos")" "$codex_version" "$(clean "$("$bun_bin" --version 2>/dev/null)")" \
    "$home_name" "$(clean "$codex_processes")" "$(clean "$herdr_note")" "$(clean "$stopped_early")" >"$results/meta.json"
}

write_report() {
  stop_listener
  if "$bun_bin" "$here/analyze.ts" report --results "$results"; then
    say "the report: $results/report.md"
  else
    say "could not write the report from $results"
  fi
}

started_at=""
snapshots_begun=0
on_signal() {
  trap - INT TERM HUP
  stopped_early="stopped by a signal (exit $1)"
  local pid waited=0 status
  pid="$(cat "$pidfile" 2>/dev/null || true)"
  [ -z "${pid:-$session_pid}" ] || kill -TERM "${pid:-$session_pid}" 2>/dev/null
  if [ -n "$wrapper_pid" ]; then
    # The session runner ends when its session does; it is ended itself if it lingers.
    while kill -0 "$wrapper_pid" 2>/dev/null && [ "$waited" -lt 50 ]; do
      sleep 0.1
      waited=$((waited + 1))
    done
    kill -TERM "$wrapper_pid" 2>/dev/null
    wait "$wrapper_pid" 2>/dev/null
    status=$?
    [ -z "$current_run" ] || record_run "$status" "SIGTERM from the harness, itself stopped by a signal"
  fi
  if [ -n "$herdr_pid" ]; then
    # The herdr-core runner ends its session with hc kill, and records the run.
    kill -TERM "$herdr_pid" 2>/dev/null
    wait "$herdr_pid" 2>/dev/null
  fi
  stop_herdr
  rm -f "$pidfile"
  if [ -n "$results" ] && [ -d "$results" ]; then
    [ "$snapshots_begun" = 0 ] || snapshot after
    write_meta "$started_at"
    write_report
  else
    stop_listener
  fi
  exit "$1"
}

proof() {
  local stamp n scenario count listener_state
  preflight
  make_private
  stamp="$(date -u +%Y%m%dT%H%M%SZ)"
  started_at="$(date -u +%Y-%m-%dT%H:%M:%SZ)"
  if [ -z "$results" ]; then
    results="$results_root/$stamp"
  fi
  mkdir -p "$results" || fail 70 "could not make $results"
  results="$(cd "$results" && pwd -P)"
  mkdir -p "$results_root" && printf '%s\n' "$results" >"$results_root/latest"
  trap 'on_signal 130' INT
  trap 'on_signal 143' TERM
  trap 'on_signal 129' HUP
  say "results in $results; private folder $private; Codex $codex_version"
  write_meta "$started_at"
  if [ "$(uname -s)" = "Darwin" ] && command -v caffeinate >/dev/null 2>&1; then
    set -m
    caffeinate -i -w $$ </dev/null >/dev/null 2>&1 &
    set +m
  fi

  "$bun_bin" build "$here/notify.ts" --compile --no-compile-autoload-dotenv --no-compile-autoload-bunfig \
    --outfile "$notify_bin" >>"$results/harness.log" 2>&1 || fail 70 "could not build the notify program: see $results/harness.log"
  say "timing the notify program alone"
  "$bun_bin" "$here/selftest.ts" --notify "$notify_bin" --folder "$private" --tries 20 --out "$results/selftest.jsonl" |
    tee -a "$results/harness.log"
  "$bun_bin" "$here/codex-home.ts" own-notify --home "$codex_home" >"$results/own-notify.json" ||
    say "could not read whether config.toml sets notify"
  make_tui_env
  snapshots_begun=1
  snapshot before
  make_scratch
  start_listener

  for scenario in control exec stopped sigint api-error; do
    case "$scenario" in
      control) count="$control_runs" listener_state=on ;;
      exec) count="$exec_runs" listener_state=on ;;
      stopped) count="$stopped_runs" listener_state=stopped ;;
      sigint) count="$sigint_runs" listener_state=on ;;
      api-error) count="$api_error_runs" listener_state=on ;;
    esac
    [ "$count" -gt 0 ] || continue
    [ "$listener_state" = on ] || stop_listener
    say "$count codex exec runs: $scenario, the listener $listener_state"
    n=0
    while [ "$n" -lt "$count" ]; do
      run_exec "$scenario" "$listener_state"
      n=$((n + 1))
    done
    [ "$listener_state" = on ] || start_listener
    [ "$scenario" != control ] || snapshot after-control
  done
  snapshot after-exec

  if [ "$herdr" = 1 ] && [ $((herdr_turns + herdr_waits)) -gt 0 ]; then
    say "the TUI under a scratch herdr-core core"
    if start_herdr; then
      run_herdr herdr-control
      snapshot after-herdr-control
      for scenario in herdr-turn herdr-wait; do
        case "$scenario" in
          herdr-turn) count="$herdr_turns" ;;
          herdr-wait) count="$herdr_waits" ;;
        esac
        n=0
        while [ "$n" -lt "$count" ]; do
          run_herdr "$scenario"
          n=$((n + 1))
        done
      done
      stop_herdr
    fi
  else
    herdr_note="not run: --no-herdr"
  fi

  snapshot after
  trap - INT TERM HUP
  write_meta "$started_at"
  write_report
}

case "$command_name" in
  report)
    [ -n "$bun_bin" ] || fail 69 "bun is not on PATH"
    if [ -z "$results" ]; then
      [ -f "$results_root/latest" ] || fail 64 "no results yet: name a results folder"
      results="$(cat "$results_root/latest")"
    fi
    [ -d "$results" ] || fail 64 "$results is not a folder"
    exec "$bun_bin" "$here/analyze.ts" report --results "$results"
    ;;
  clean)
    if [ -S "$socket" ]; then fail 64 "a listener seems to be running ($socket): stop the proof first"; fi
    [ -e "$private" ] || fail 0 "there is no private folder at $private"
    # Only a folder this script made: this user's, mode 700, holding the notify program or
    # the scratch folder, and never the home folder or the root.
    if [ "$private" = "/" ] || [ "$private" = "$HOME" ] || [ "$private" = "$tmp_base" ] ||
      { [ ! -e "$private/bin/notify" ] && [ ! -e "$private/scratch/README.txt" ]; }; then
      fail 64 "$private does not look like the proof's private folder: remove it yourself if it is"
    fi
    [ -z "$bun_bin" ] || problem="$("$bun_bin" "$here/folder.ts" "$private")" ||
      fail 64 "$private is not the proof's private folder: $problem"
    if [ -n "$bun_bin" ] && [ -f "$private/herdr/scratch.json" ]; then
      "$bun_bin" "$here/herdr.ts" stop --private "$private" || say "could not stop the scratch herdr-core core"
    fi
    rm -rf "${private:?}" && say "removed $private"
    ;;
  proof)
    if [ "$dry_run" = 1 ]; then dry_run; else proof; fi
    ;;
esac
