#!/usr/bin/env bash
# The Claude Code hooks proof, on the owner's Mac (CC-9). It finds out whether Claude Code's
# hooks can tell a listener, over a Unix socket in a private folder, when a session starts,
# ends a turn, waits for the person, stops waiting and ends, with session_id, cwd and
# transcript_path, and how fast. Everything it tries comes from a throwaway settings file
# passed with --settings: no settings file of anyone's is changed. The method, the
# thresholds and the results are in docs/proofs/claude-code-hooks.md.
#
# From the repository root, with two terminals:
#
#   tools/hooks-proof/run.sh mark      in the second terminal first: the owner's marker, where
#                                      you press a key when you see a state on the session's
#                                      screen (c measures your reaction time first)
#   tools/hooks-proof/run.sh           in the first: the whole proof, about 45 minutes
#   tools/hooks-proof/run.sh --dry-run every step, command and fixed prompt; nothing runs
#   tools/hooks-proof/run.sh report [<results folder>]   writes report.md again
#   tools/hooks-proof/run.sh clean     removes the private folder (scratch, logs, socket)
#
#   --runs N          automated runs with the listener on (20)
#   --stopped N       automated runs with the listener stopped, for the debug log (5)
#   --api-error N     automated runs with a model that does not exist, to try StopFailure (2)
#   --sigint N        automated runs the harness interrupts with SIGINT, to try Interrupt (3)
#   --no-interactive  no runs driven by the owner;  --only-interactive  only those
#   --results <dir>   add to this results folder rather than start one
#   --keep-debug      keep Claude Code's debug logs in the private folder; by default each
#                     is deleted once its Hooks: lines are read, since it can hold the
#                     conversation
#
# Each session starts as `claude --settings <throwaway file> … "<fixed prompt>"` in the
# scratch folder, a git repository of its own in the private folder, outside any
# CC-bound repository. The automated runs add -p. The owner drives the others, and the
# harness only passes the first prompt: nothing here types into a session, answers a
# prompt or presses a key in one. A session the harness ends, it ends with a signal (the
# automated runs at their time limit or in the SIGINT runs, the owner's when they press x
# in the marker). It never passes --bare, which would skip the hooks.
#
# What it writes:
#   <private>/ = $TMPDIR/cc-hooks-proof-<uid>, mode 700: the socket l.sock, the hook
#     executable bin/hook, a settings file a run under settings/, the scratch repository
#     scratch/, each automated run's stderr under stderr/, and the debug logs under debug/
#     until they are read. Nothing in it goes back to anyone.
#   build/hooks-proof/<UTC time>/, ignored by git, holding no value from any session:
#     report.md     what to send back: each threshold met or not, and every table
#     runs.jsonl    a run a line: scenario, who drove it, listener on or stopped, exit, time
#     events.jsonl  a hook a line, as the listener recorded it: names, sizes, times
#     marks.jsonl   the owner's marks and reaction times
#     hooks-debug.jsonl  the Hooks: lines of the debug logs: the proof's, and the names of
#                   the person's own hooks that ran alongside
#     own-hooks.json  the hooks the person's own settings files configure, names only
#     selftest.jsonl  the hook timed alone;  meta.json  versions;  harness.log, listener.log
#
# It needs: an Apple silicon Mac, Claude Code signed in (claude on PATH, or
# HOOKS_PROOF_CLAUDE), bun 1.4.4 and git. It exits 0 when it ran to the end, whatever the
# thresholds say (the report says that), 64 on a usage error, 69 when something it needs
# is missing, 70 when a step of its own failed, and 129, 130 or 143 on SIGHUP, Ctrl-C or
# SIGTERM, after writing the report of what it has.
#
# On Linux it runs only as --dry-run, or against a stand-in claude for its own test
# (tools/hooks-proof/test.sh): HOOKS_PROOF_CLAUDE must name a file marked as one.
set -uo pipefail

here="$(cd "$(dirname "$0")" && pwd -P)"
repo="$(cd "$here/../.." && pwd -P)"

BRANCH="cc-hooks-proof"
MIN_VERSION="2.1.335"
BUN_PIN="1.4.4"
# Seconds before an automated run is ended, and before a sigint run gets its SIGINT. The
# test shortens them.
RUN_LIMIT="${HOOKS_PROOF_RUN_LIMIT:-240}"
SIGINT_AFTER="${HOOKS_PROOF_SIGINT_AFTER:-20}"
STANDIN_MARK="hooks-proof stand-in"

usage() {
  sed -n '/^# From the repository root/,/^#                     conversation$/p' "$0" | sed 's/^# \{0,1\}//'
}

command_name="proof"
dry_run=0
auto_runs=20
stopped_runs=5
api_error_runs=2
sigint_runs=3
automated=1
interactive=1
keep_debug=0
results=""
case "${1:-}" in
  mark | report | clean)
    command_name="$1"
    shift
    ;;
esac
while [ "$#" -gt 0 ]; do
  case "$1" in
    --dry-run) dry_run=1 ;;
    --runs | --stopped | --api-error | --sigint)
      if ! [[ "${2:-}" =~ ^[0-9]+$ ]]; then
        echo "hooks-proof: $1 takes a number" >&2
        exit 64
      fi
      case "$1" in
        --runs) auto_runs="$2" ;;
        --stopped) stopped_runs="$2" ;;
        --api-error) api_error_runs="$2" ;;
        --sigint) sigint_runs="$2" ;;
      esac
      shift
      ;;
    --no-interactive) interactive=0 ;;
    --only-interactive) automated=0 ;;
    --keep-debug) keep_debug=1 ;;
    --results)
      if [ -z "${2:-}" ]; then
        echo "hooks-proof: --results takes a folder" >&2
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
        echo "hooks-proof: unknown argument $1" >&2
        usage >&2
        exit 64
      fi
      ;;
  esac
  shift
done

tmp_base="${TMPDIR:-/tmp}"
tmp_base="${tmp_base%/}"
private="${HOOKS_PROOF_PRIVATE:-$tmp_base/cc-hooks-proof-$(id -u)}"
socket="$private/l.sock"
hook_bin="$private/bin/hook"
scratch="$private/scratch"
pidfile="$private/session.pid"
current="$private/current-run"
results_root="${HOOKS_PROOF_RESULTS:-$repo/build/hooks-proof}"
bun_bin="${HOOKS_PROOF_BUN:-$(command -v bun 2>/dev/null || true)}"

say() {
  printf 'hooks-proof: %s\n' "$*"
  if [ -n "$results" ] && [ -d "$results" ]; then
    printf '%s %s\n' "$(date -u +%H:%M:%S)" "$*" >>"$results/harness.log"
  fi
}
fail() {
  printf 'hooks-proof: %s\n' "$2" >&2
  exit "$1"
}

# The fixed prompts, a scenario each. The automated ones run with -p; the owner drives the
# others. None of them names this repository or anything of the owner's. The backquotes are
# the prompts' own, for Claude to read, and expand nothing.
# shellcheck disable=SC2016
prompt_for() {
  case "$1" in
    auto | stopped)
      printf '%s' 'This is a test run for a hooks harness. Run the shell command `ls`, then the shell command `ls no-such-directory`, and say in one short sentence what each printed. Then create a file named out.txt that contains the word done.'
      ;;
    api-error) printf '%s' 'Say hello in one word.' ;;
    sigint) printf '%s' 'Run the shell command `sleep 30`, then say done in one word.' ;;
    permission) printf '%s' 'Create a file named hello.txt that contains the word hello, then tell me in one sentence that you are done.' ;;
    question) printf '%s' 'Use the AskUserQuestion tool to ask me whether I prefer red or blue. Then write my answer into a file named colour.txt.' ;;
    plan) printf '%s' 'Make a plan to create a file named plan.txt that holds one line, and present it for my approval. Do not create the file before I approve the plan.' ;;
    elicitation) printf '%s' 'Call the ask_colour tool of the cc-hooks-proof MCP server once, and tell me in one sentence what it returned.' ;;
    interrupt) printf '%s' 'Run the shell command `sleep 60`, then say done in one word.' ;;
  esac
}

# The flags each scenario adds between --debug-file and the prompt. Every list ends with a
# flag that takes one value, so the prompt after it is never read as one of the values of
# a list flag (--allowedTools and --mcp-config take several). --permission-mode is given
# so that a default mode in the person's settings does not decide what prompts.
flags=()
flags_for() {
  case "$1" in
    auto | stopped) flags=(-p --allowedTools 'Bash(ls)' 'Bash(ls *)' --permission-mode default --max-turns 8) ;;
    api-error) flags=(-p --model cc-hooks-proof-no-such-model --permission-mode default --max-turns 1) ;;
    sigint) flags=(-p --allowedTools 'Bash(sleep *)' --permission-mode default --max-turns 4) ;;
    plan) flags=(--permission-mode plan) ;;
    elicitation) flags=(--mcp-config "$private/mcp.json" --permission-mode default) ;;
    *) flags=(--permission-mode default) ;;
  esac
}

instructions_for() {
  case "$1" in
    permission)
      cat <<'EOF'
  Claude will ask to create hello.txt.
  - When the session's screen appears, press s in the marker.
  - When the permission prompt appears, press p, then wait at least 10 seconds without
    typing in the session (Notification permission_prompt comes at about 6 seconds).
  - Approve with "Yes" (not "don't ask again"), with your own key.
  - When Claude's reply ends, press t, then do not type in the session for 75 seconds
    (Notification idle_prompt comes at about 60 seconds).
  - Then press x in the marker to end the session.
EOF
      ;;
    question)
      cat <<'EOF'
  Claude will ask you a question with two choices, then ask to write a file.
  - s when the screen appears; q when the question appears, then wait 10 seconds and answer.
  - p when the permission prompt for the file appears; approve with "Yes".
  - t when the reply ends; then x in the marker.
EOF
      ;;
    plan)
      cat <<'EOF'
  The session starts in plan mode, and Claude will present a plan for your approval.
  - s when the screen appears; q when the plan approval appears, then wait 10 seconds.
  - Approve or reject the plan, as you like. If Claude then asks to write a file, press p
    and approve with "Yes".
  - t when a reply ends; then x in the marker.
EOF
      ;;
    elicitation)
      cat <<'EOF'
  Claude will call the proof's own MCP server, which asks you a question in a form.
  - s when the screen appears; p when the permission prompt for the MCP tool appears, and
    approve it with "Yes".
  - q when the form appears, then wait 10 seconds without typing (Notification
    elicitation_dialog comes at about 6 seconds); then answer or decline, as you like.
  - t when the reply ends; then x in the marker.
EOF
      ;;
    interrupt)
      cat <<'EOF'
  Claude will ask to run `sleep 60`.
  - s when the screen appears; p at the permission prompt, and approve with "Yes".
  - While the command runs, press Esc in the session yourself, and t in the marker when
    the screen shows the turn stopped.
  - Then x in the marker.
EOF
      ;;
  esac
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

claude_command() { # scenario settings debug
  flags_for "$1"
  quoted "${claude_bin:-claude}" --settings "$2" --debug-file "$3" ${flags[@]+"${flags[@]}"} "$(prompt_for "$1")"
}

# ------------------------------------------------------------------------------------------
# The dry run.

dry_run() {
  local stamp="<UTC time>" scenario
  claude_bin="${HOOKS_PROOF_CLAUDE:-claude}"
  echo "hooks-proof: dry run: this lists every step and runs nothing."
  echo
  echo "Private folder (mode 700): $private"
  echo "Results: ${results:-$results_root/$stamp}"
  echo
  echo "1. Preflight: an Apple silicon Mac not under Rosetta; claude, bun $BUN_PIN and git on"
  echo "   PATH; Claude Code $MIN_VERSION or later (Interrupt), read with: $(quoted "$claude_bin" --version)"
  echo "   The private folder is made with mode 700, outside any git repository, and refused"
  echo "   if it is a link, another user's or open to others; the socket path must fit in 100 bytes."
  echo "2. Build the hook: $(quoted bun build "$here/hook.ts" --compile --no-compile-autoload-dotenv --no-compile-autoload-bunfig --outfile "$hook_bin")"
  echo "3. Time the hook alone, 20 tries a case: $(quoted bun "$here/selftest.ts" --hook "$hook_bin" --folder "$private" --tries 20 --out "<results>/selftest.jsonl")"
  echo "4. List the person's own hooks, read-only: $(quoted bun "$here/analyze.ts" own-hooks)"
  echo "5. The scratch repository: git init $scratch, on the branch $BRANCH, one commit;"
  echo "   reset with git reset --hard and git clean -fdx before each run."
  echo "6. Start the listener: $(quoted bun "$here/listener.ts" --socket "$socket" --out "<results>" --scratch "$scratch" --branch "$BRANCH")"
  echo "   and the MCP configuration for the elicitation run: $(quoted bun "$here/settings.ts" mcp --bun "<bun>" --server "$here/mcp-elicit.ts")"
  echo
  if [ "$automated" = 1 ]; then
    echo "7. Automated runs, in the scratch folder, stdin from /dev/null, stdout discarded,"
    echo "   each with its own settings file (bun settings.ts hooks --hook … --socket … --run <run>),"
    echo "   ended with SIGINT, then SIGTERM, then SIGKILL if still running after $RUN_LIMIT s:"
    for scenario in auto stopped api-error sigint; do
      case "$scenario" in
        auto) [ "$auto_runs" -gt 0 ] || continue; echo "   $auto_runs × auto, listener on:" ;;
        stopped) [ "$stopped_runs" -gt 0 ] || continue; echo "   $stopped_runs × stopped, the listener stopped first:" ;;
        api-error) [ "$api_error_runs" -gt 0 ] || continue; echo "   $api_error_runs × api-error, listener on:" ;;
        sigint) [ "$sigint_runs" -gt 0 ] || continue; echo "   $sigint_runs × sigint, listener on, SIGINT from the harness after $SIGINT_AFTER s:" ;;
      esac
      echo "     $(claude_command "$scenario" "$private/settings/$scenario-01.json" "$private/debug/$scenario-01.log")"
    done
    echo
  fi
  if [ "$interactive" = 1 ]; then
    echo "8. The owner's runs, one at a time, each started when the owner presses Enter here,"
    echo "   in this terminal's foreground; the owner marks states in the marker (run.sh mark):"
    for scenario in permission question plan elicitation interrupt; do
      echo "   $scenario:"
      echo "     $(claude_command "$scenario" "$private/settings/owner-$scenario-01.json" "$private/debug/owner-$scenario-01.log")"
      instructions_for "$scenario" | sed 's/^/   /'
    done
    echo
  fi
  echo "9. Stop the listener, read each debug log's Hooks: lines, delete the log, and write"
  echo "   <results>/report.md: $(quoted bun "$here/analyze.ts" report --results "<results>")"
  echo
  echo "The settings file for the run auto-01, as bun settings.ts writes it:"
  if [ -n "$bun_bin" ]; then
    "$bun_bin" "$here/settings.ts" hooks --hook "$hook_bin" --socket "$socket" --run auto-01
  else
    echo "  (bun is not on PATH here, so it is not shown)"
  fi
}

# ------------------------------------------------------------------------------------------
# The steps.

claude_bin=""
claude_version=""
listener_pid=""
session_pid=""
stopped_early=""

preflight() {
  local system arch translated
  system="$(uname -s)"
  arch="$(uname -m)"
  if [ "$system" = "Darwin" ]; then
    [ "$arch" = "arm64" ] || fail 69 "this is an Apple silicon proof, and this shell is $arch"
    translated="$(sysctl -n sysctl.proc_translated 2>/dev/null || echo 0)"
    [ "$translated" != "1" ] || fail 69 "this shell runs under Rosetta: open an arm64 terminal"
    claude_bin="${HOOKS_PROOF_CLAUDE:-$(command -v claude 2>/dev/null || true)}"
  else
    # Off a Mac, only the stand-in of this script's test is ever run.
    if [ -z "${HOOKS_PROOF_CLAUDE:-}" ] || ! grep -qF "$STANDIN_MARK" "$HOOKS_PROOF_CLAUDE" 2>/dev/null; then
      fail 69 "this runs Claude Code sessions on the owner's Mac only; here, try --dry-run"
    fi
    claude_bin="$HOOKS_PROOF_CLAUDE"
  fi
  if [ -z "$claude_bin" ] || [ ! -x "$claude_bin" ]; then
    fail 69 "claude is not on PATH (install Claude Code, or set HOOKS_PROOF_CLAUDE)"
  fi
  if [ -z "$bun_bin" ] || [ ! -x "$bun_bin" ]; then
    fail 69 "bun is not on PATH: curl -fsSL https://bun.sh/install | bash -s bun-v$BUN_PIN"
  fi
  command -v git >/dev/null 2>&1 || fail 69 "git is not on PATH (Xcode's command line tools have it)"

  claude_version="$("$claude_bin" --version 2>/dev/null </dev/null | head -n 1)"
  claude_version="$(clean "${claude_version%% *}")"
  [ -n "$claude_version" ] || fail 69 "claude --version did not answer: is Claude Code installed and signed in?"
  if ! version_at_least "$claude_version" "$MIN_VERSION"; then
    say "Claude Code $claude_version is older than $MIN_VERSION: the Interrupt hook needs $MIN_VERSION, and the debug log's Hooks: lines 2.1.296; the run goes on and the report shows what came"
  fi
  local bun_version
  bun_version="$("$bun_bin" --version 2>/dev/null)"
  [ "$bun_version" = "$BUN_PIN" ] || say "bun is $bun_version, and the repository pins $BUN_PIN; the run goes on"
}

make_private() {
  local problem
  if [ ! -e "$private" ]; then
    (umask 077 && mkdir -p "$private") || fail 70 "could not make $private"
    chmod 700 "$private"
  fi
  problem="$("$bun_bin" "$here/folder.ts" "$private")" || fail 69 "the private folder is not fit: $problem (remove it, or set HOOKS_PROOF_PRIVATE)"
  if git -C "$private" rev-parse --show-toplevel >/dev/null 2>&1; then
    fail 69 "$private is inside a git repository: set HOOKS_PROOF_PRIVATE to a folder outside one"
  fi
  local dir="$private"
  while [ -n "$dir" ] && [ "$dir" != "/" ]; do
    [ ! -f "$dir/.zones/board.json" ] || fail 69 "$private is inside a CC-bound repository ($dir)"
    dir="$(dirname "$dir")"
  done
  [ "${#socket}" -le 100 ] || fail 69 "the socket path is ${#socket} bytes, and macOS takes 104 at most: set HOOKS_PROOF_PRIVATE to a shorter folder"
  mkdir -p "$private/bin" "$private/settings" "$private/debug" "$private/stderr" || fail 70 "could not fill $private"
}

make_scratch() {
  [ ! -d "$scratch/.git" ] || return 0
  rm -rf "${scratch:?}"
  if ! {
    mkdir -p "$scratch" &&
      git -C "$scratch" init -q &&
      git -C "$scratch" symbolic-ref HEAD "refs/heads/$BRANCH" &&
      printf 'A scratch folder for the Claude Code hooks proof (CC-9).\n' >"$scratch/README.txt" &&
      git -C "$scratch" add README.txt &&
      git -C "$scratch" -c user.name="hooks proof" -c user.email="hooks-proof@localhost" \
        -c commit.gpgsign=false -c core.hooksPath=/dev/null commit -q -m "The scratch folder"
  }; then
    fail 70 "could not make the scratch repository $scratch"
  fi
}

reset_scratch() {
  git -C "$scratch" checkout -q "$BRANCH" 2>/dev/null
  if ! { git -C "$scratch" reset -q --hard && git -C "$scratch" clean -fdxq; }; then
    fail 70 "could not reset $scratch"
  fi
}

# The listener gets a process group of its own (set -m for the one start), so that a Ctrl-C
# the owner presses in a session, which reaches the terminal's whole foreground group, never
# reaches it.
start_listener() {
  rm -f "$socket"
  set -m
  "$bun_bin" "$here/listener.ts" --socket "$socket" --out "$results" --scratch "$scratch" --branch "$BRANCH" \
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
  echo $((have + 1))
}

prepare_run() { # run scenario driver
  reset_scratch
  "$bun_bin" "$here/settings.ts" hooks --hook "$hook_bin" --socket "$socket" --run "$1" >"$private/settings/$1.json" ||
    fail 70 "could not write the settings file for $1"
  rm -f "$pidfile"
  printf '{"run":"%s","scenario":"%s","driver":"%s"}\n' "$1" "$2" "$3" >"$current"
}

finish_run() { # run scenario driver listener exit seconds ended_by
  local debug="$private/debug/$1.log"
  rm -f "$current" "$pidfile"
  "$bun_bin" "$here/analyze.ts" debug --log "$debug" --run "$1" --hook "$hook_bin" >>"$results/hooks-debug.jsonl" ||
    say "could not read the debug log of $1"
  [ "$keep_debug" = 1 ] || rm -f "$debug"
  printf '{"run":"%s","scenario":"%s","driver":"%s","listener":"%s","exit":%s,"seconds":%s,"ended_by":"%s","claude_version":"%s"}\n' \
    "$1" "$2" "$3" "$4" "$5" "$6" "$(clean "$7")" "$claude_version" >>"$results/runs.jsonl"
  local got=0
  [ ! -f "$results/events.jsonl" ] || got="$(grep -c "\"run\":\"$1\"" "$results/events.jsonl")"
  say "$1: exit $5 after $6 s, ended by $7; the listener has $got hooks of it"
}

run_automated() { # scenario number listener
  local scenario="$1" run listener="$3" settings debug began elapsed status stage=0 stage_at=0 ended_by="itself" sent=0
  run="$scenario-$(printf '%02d' "$2")"
  prepare_run "$run" "$scenario" automated
  settings="$private/settings/$run.json"
  debug="$private/debug/$run.log"
  flags_for "$scenario"
  began="$(date +%s)"
  # Job control for this one start, so the session gets its own process group and does not
  # inherit the SIGINT that a script's background jobs otherwise ignore.
  set -m
  (cd "$scratch" && exec sh -c 'echo $$ >"$1"; shift; exec "$@"' sh "$pidfile" \
    "$claude_bin" --settings "$settings" --debug-file "$debug" ${flags[@]+"${flags[@]}"} "$(prompt_for "$scenario")") \
    </dev/null >/dev/null 2>"$private/stderr/$run.log" &
  session_pid=$!
  set +m
  while kill -0 "$session_pid" 2>/dev/null; do
    elapsed=$(($(date +%s) - began))
    if [ "$scenario" = "sigint" ] && [ "$sent" = 0 ] && [ "$elapsed" -ge "$SIGINT_AFTER" ]; then
      kill -INT "$session_pid" 2>/dev/null
      sent=1 stage=1 stage_at="$elapsed"
      ended_by="SIGINT from the harness at ${elapsed} s"
    fi
    if [ "$stage" = 0 ] && [ "$elapsed" -ge "$RUN_LIMIT" ]; then
      kill -INT "$session_pid" 2>/dev/null
      stage=1 stage_at="$elapsed" ended_by="SIGINT at the time limit"
    elif [ "$stage" = 1 ] && [ "$elapsed" -ge $((stage_at + 15)) ]; then
      kill -TERM "$session_pid" 2>/dev/null
      stage=2 stage_at="$elapsed" ended_by="SIGTERM at the time limit"
    elif [ "$stage" = 2 ] && [ "$elapsed" -ge $((stage_at + 15)) ]; then
      kill -KILL "$session_pid" 2>/dev/null
      stage=3 ended_by="SIGKILL at the time limit"
    fi
    sleep 1
  done
  wait "$session_pid"
  status=$?
  session_pid=""
  finish_run "$run" "$scenario" automated "$listener" "$status" "$(($(date +%s) - began))" "$ended_by"
}

run_owner() { # scenario number
  local scenario="$1" run answer began status ended_by
  run="owner-$scenario-$(printf '%02d' "$2")"
  echo
  say "the owner's run $run"
  instructions_for "$scenario"
  printf 'Press Enter to start it, s to skip it, q to stop the owner'"'"'s runs: '
  read -r answer || answer="q"
  case "$answer" in
    s | S) return 0 ;;
    q | Q) return 1 ;;
  esac
  prepare_run "$run" "$scenario" owner
  flags_for "$scenario"
  began="$(date +%s)"
  # Ctrl-C belongs to the session while it runs: the harness only notes it.
  trap ':' INT
  (cd "$scratch" && exec sh -c 'echo $$ >"$1"; shift; exec "$@"' sh "$pidfile" \
    "$claude_bin" --settings "$private/settings/$run.json" --debug-file "$private/debug/$run.log" \
    ${flags[@]+"${flags[@]}"} "$(prompt_for "$scenario")")
  status=$?
  trap 'on_signal 130' INT
  ended_by="the owner, in the session"
  if [ -f "$results/marks.jsonl" ] && grep -qF "\"what\":\"end-signal\",\"run\":\"$run\"" "$results/marks.jsonl"; then
    ended_by="SIGTERM from the marker"
  fi
  finish_run "$run" "$scenario" owner on "$status" "$(($(date +%s) - began))" "$ended_by"
  return 0
}

write_meta() {
  local macos commit
  if [ "$(uname -s)" = "Darwin" ]; then macos="$(sw_vers -productVersion 2>/dev/null)"; else macos="not macOS: $(uname -s)"; fi
  commit="$(git -C "$repo" rev-parse --short HEAD 2>/dev/null || echo unknown)"
  printf '{"commit":"%s","started":"%s","macos":"%s","claude_version":"%s","bun":"%s","stopped_early":"%s"}\n' \
    "$(clean "$commit")" "$(clean "$1")" "$(clean "$macos")" "$claude_version" \
    "$(clean "$("$bun_bin" --version 2>/dev/null)")" "$(clean "$stopped_early")" >"$results/meta.json"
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
on_signal() {
  trap - INT TERM HUP
  stopped_early="stopped by a signal (exit $1)"
  if [ -n "$session_pid" ]; then
    kill -TERM "$session_pid" 2>/dev/null
    wait "$session_pid" 2>/dev/null
  fi
  rm -f "$current" "$pidfile"
  if [ -n "$results" ] && [ -d "$results" ]; then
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
  say "results in $results; private folder $private; Claude Code $claude_version"
  write_meta "$started_at"
  if [ "$(uname -s)" = "Darwin" ] && command -v caffeinate >/dev/null 2>&1; then
    set -m
    caffeinate -i -w $$ </dev/null >/dev/null 2>&1 &
    set +m
  fi

  "$bun_bin" build "$here/hook.ts" --compile --no-compile-autoload-dotenv --no-compile-autoload-bunfig \
    --outfile "$hook_bin" >>"$results/harness.log" 2>&1 || fail 70 "could not build the hook: see $results/harness.log"
  say "timing the hook alone"
  "$bun_bin" "$here/selftest.ts" --hook "$hook_bin" --folder "$private" --tries 20 --out "$results/selftest.jsonl" |
    tee -a "$results/harness.log"
  "$bun_bin" "$here/analyze.ts" own-hooks >"$results/own-hooks.json" || say "could not list the person's own hooks"
  "$bun_bin" "$here/settings.ts" mcp --bun "$bun_bin" --server "$here/mcp-elicit.ts" >"$private/mcp.json" ||
    fail 70 "could not write the MCP configuration"
  make_scratch
  start_listener

  if [ "$automated" = 1 ]; then
    for scenario in auto stopped api-error sigint; do
      case "$scenario" in
        auto) count="$auto_runs" listener_state=on ;;
        stopped) count="$stopped_runs" listener_state=stopped ;;
        api-error) count="$api_error_runs" listener_state=on ;;
        sigint) count="$sigint_runs" listener_state=on ;;
      esac
      [ "$count" -gt 0 ] || continue
      [ "$listener_state" = on ] || stop_listener
      say "$count automated runs: $scenario, the listener $listener_state"
      n=0
      while [ "$n" -lt "$count" ]; do
        run_automated "$scenario" "$(next_number "$scenario")" "$listener_state"
        n=$((n + 1))
      done
      [ "$listener_state" = on ] || start_listener
    done
  fi

  if [ "$interactive" = 1 ]; then
    say "the owner's runs: open a second terminal on this checkout and run tools/hooks-proof/run.sh mark there first"
    for scenario in permission question plan elicitation interrupt; do
      run_owner "$scenario" "$(next_number "$scenario")" || break
    done
  fi

  trap - INT TERM HUP
  write_meta "$started_at"
  write_report
}

case "$command_name" in
  mark)
    [ -n "$bun_bin" ] || fail 69 "bun is not on PATH"
    exec "$bun_bin" "$here/mark.ts" --private "$private"
    ;;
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
    # Only a folder this script made: this user's, mode 700, holding the hook or the scratch
    # repository, and never the home folder or the root.
    if [ "$private" = "/" ] || [ "$private" = "$HOME" ] || [ "$private" = "$tmp_base" ] ||
      { [ ! -e "$private/bin/hook" ] && [ ! -e "$private/scratch/README.txt" ]; }; then
      fail 64 "$private does not look like the proof's private folder: remove it yourself if it is"
    fi
    [ -z "$bun_bin" ] || problem="$("$bun_bin" "$here/folder.ts" "$private")" ||
      fail 64 "$private is not the proof's private folder: $problem"
    rm -rf "${private:?}" && say "removed $private"
    say "Claude Code keeps its own record of the scratch folder's sessions; to remove it too: claude purge $scratch"
    ;;
  proof)
    if [ "$dry_run" = 1 ]; then dry_run; else proof; fi
    ;;
esac
