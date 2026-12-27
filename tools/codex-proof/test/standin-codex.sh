#!/usr/bin/env bash
# codex-proof stand-in: not Codex. A stand-in for `codex`, for tools/codex-proof/test.sh only
# (CC-54): run.sh runs a codex off a Mac only when CODEX_PROOF_CODEX names a file that
# carries the words on the first line above.
#
# It writes each call's arguments to $HOME/.standin/calls, answers --version, and otherwise
# plays a session in the folder it starts in. `codex exec --json` prints the JSONL events
# the source documents; the TUI writes Codex's OSC 7501 reports to its terminal, which is
# herdr-core's. A session given -c notify=[…] runs that program as Codex does at the turn's
# end, not waited for and with nothing on its stdin, stdout or stderr, with the payload the
# source documents appended: every value in it, and in everything else the stand-in prints
# or writes, is a canary. It writes to Codex's home what Codex keeps of a session: a log
# line, a TUI session's rollout (never with --ephemeral), and a history line unless given
# -c history.persistence="none"; never a setting, unless $HOME/.standin/touch-config exists.
#
# An exec session with the model cc-codex-proof-no-such-model fails its turn; one whose
# prompt says sleep 30, or any while $HOME/.standin/slow exists, waits in its tool for a
# signal, and SIGINT then ends the turn as interrupted. The TUI asked to create a file
# waits for an approval; after a turn it waits for its person. SIGHUP and SIGTERM end any
# session. Like Codex, exec refuses a folder outside a git repository without
# --skip-git-repo-check.
set -uo pipefail

state="$HOME/.standin"
mkdir -p "$state"
jq -nc '$ARGS.positional' --args -- "$@" >>"$state/calls"
if [ "${1:-}" = "--version" ]; then
  echo "codex-cli 9.9.999"
  exit 0
fi

mode=tui
if [ "${1:-}" = "exec" ]; then
  mode="exec"
  shift
fi
json=0 ephemeral=0 skip=0 notify="" history="save-all" model="" prompt=""
while [ "$#" -gt 0 ]; do
  case "$1" in
    --json) json=1 && shift ;;
    --ephemeral) ephemeral=1 && shift ;;
    --skip-git-repo-check) skip=1 && shift ;;
    --no-daemon) shift ;;
    --sandbox | -s | --ask-for-approval | -a) shift 2 ;;
    --model | -m) model="$2" && shift 2 ;;
    -c | --config)
      case "$2" in
        notify=*) notify="${2#notify=}" ;;
        history.persistence=*) history="${2#history.persistence=}" ;;
      esac
      shift 2
      ;;
    --trust | --dangerously-bypass-approvals-and-sandbox | --dangerously-bypass-hook-trust | --full-auto | --yolo)
      echo "stand-in: $1 is never passed" >&2
      exit 97
      ;;
    -*)
      echo "stand-in: an unknown flag $1" >&2
      exit 96
      ;;
    *) prompt="$1" && shift ;;
  esac
done
if [ "$mode" = exec ] && [ "$skip" = 0 ] && ! git rev-parse --show-toplevel >/dev/null 2>&1; then
  echo "Not inside a trusted directory and --skip-git-repo-check was not specified." >&2
  exit 1
fi

home="${CODEX_HOME:-$HOME/.codex}"
thread="0199CANARY-$(date +%s%N)-$$"
turn="turn-CANARY-$$"
client=codex-tui
[ "$mode" = tui ] || client=codex_exec
echo "stand-in: CANARY-STDERR $prompt" >&2

# What Codex keeps of a session in its home: never a setting.
mkdir -p "$home/log"
printf '%s CANARY-LOG %s\n' "$(date +%s)" "$prompt" >>"$home/log/codex-tui.log"
[ "$history" = '"none"' ] || printf '{"session_id":"%s","text":"CANARY-HISTORY %s"}\n' "$thread" "$prompt" >>"$home/history.jsonl"
if [ "$ephemeral" = 0 ]; then
  # Named as Codex names a rollout, by the day and time its session began: here a day and time
  # in another century, which no clock of the run's own records (CC-71). test.sh looks for both
  # in the results, as fixture_day and fixture_time.
  mkdir -p "$home/sessions/1999/01/02"
  id="$(printf '%08x-%04x-4%03x-8%03x-%012x' "$RANDOM$RANDOM" "$RANDOM" "$((RANDOM % 4096))" "$((RANDOM % 4096))" "$RANDOM$RANDOM$RANDOM")"
  printf '{"CANARY":"%s"}\n' "$prompt" >"$home/sessions/1999/01/02/rollout-1999-01-02T03-04-05-$id.jsonl"
fi
[ ! -e "$state/touch-config" ] || printf 'model = "CANARY-SETTING"\n' >>"$home/config.toml"

fire_notify() {
  [ -n "$notify" ] || return 0
  local payload
  local -a argv
  mapfile -t argv < <(jq -r '.[]' <<<"$notify")
  payload="$(jq -nc --arg thread "$thread" --arg turn "$turn" --arg cwd "$PWD" --arg client "$client" --arg prompt "$prompt" \
    '{type: "agent-turn-complete", "thread-id": $thread, "turn-id": $turn, cwd: $cwd, client: $client,
      "input-messages": [$prompt + " CANARY-INPUT"], "last-assistant-message": "CANARY-REPLY: the folder holds one entry."}')"
  "${argv[@]}" "$payload" </dev/null >/dev/null 2>&1 &
}

pause_pid=""
finish() { # status
  [ -z "$pause_pid" ] || kill "$pause_pid" 2>/dev/null
  exit "$1"
}
# A wait that a signal ends at once.
pause() {
  sleep "$1" &
  pause_pid=$!
  wait "$pause_pid"
  pause_pid=""
}
trap 'finish 129' HUP
trap 'finish 143' TERM

if [ "$mode" = exec ]; then
  emit() { [ "$json" = 0 ] || printf '%s\n' "$1"; }
  # shellcheck disable=SC2317 # run by the trap below
  on_int() {
    emit '{"type":"turn.failed","error":{"message":"CANARY interrupted"}}'
    finish 130
  }
  trap on_int INT
  emit "{\"type\":\"thread.started\",\"thread_id\":\"$thread\"}"
  emit '{"type":"turn.started"}'
  if [ "$model" = "cc-codex-proof-no-such-model" ]; then
    emit '{"type":"error","message":"CANARY: the model does not exist"}'
    emit '{"type":"turn.failed","error":{"message":"CANARY: the model does not exist"}}'
    finish 1
  fi
  emit '{"type":"item.started","item":{"id":"item_0","type":"command_execution","command":"ls CANARY","aggregated_output":"","exit_code":null,"status":"in_progress"}}'
  if [ -e "$state/slow" ] || [[ "$prompt" == *"sleep 30"* ]]; then
    pause 30
  fi
  emit '{"type":"item.completed","item":{"id":"item_0","type":"command_execution","command":"ls CANARY","aggregated_output":"README.txt CANARY","exit_code":0,"status":"completed"}}'
  emit '{"type":"item.completed","item":{"id":"item_1","type":"agent_message","text":"CANARY-REPLY: the folder holds one entry."}}'
  fire_notify
  emit '{"type":"turn.completed","usage":{"input_tokens":1,"cached_input_tokens":0,"output_tokens":1,"reasoning_output_tokens":0}}'
  finish 0
fi

osc() { # state [kind]
  # shellcheck disable=SC1003 # the last backslash is half of the string terminator, ESC \
  printf '\033]7501;state=%s:app=codex%s\033\\' "$1" "${2:+:kind=$2}"
}
b64() { printf '%s' "$1" | base64 | tr -d '\n'; }
# Canaries where a real TUI puts words of its own: the window title, the status's title
# and message (base64, as OSC 7501 carries them), and a record whose id is not one the
# source names.
printf '\033]2;CANARY-TITLE %s\007' "$prompt"
printf 'CANARY-SCREEN %s\r\n' "$prompt"
# shellcheck disable=SC1003 # as in osc
printf '\033]7501;state=working:app=codex:title=%s:msg=%s\033\\' "$(b64 "CANARY-STATUS-TITLE")" "$(b64 "CANARY-STATUS-MSG $prompt")"
# shellcheck disable=SC1003 # as in osc
printf '\033]7501;state=working:app=codex:id=CANARY-record\033\\'
pause 0.5
if [[ "$prompt" == *"Create a file"* ]]; then
  osc blocked permission
  printf 'Allow CANARY-APPROVAL? [y/n]\r\n'
  pause 600
  finish 0
fi
fire_notify
osc "done"
printf 'CANARY-REPLY\r\n'
pause 600
finish 0
