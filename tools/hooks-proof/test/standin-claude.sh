#!/usr/bin/env bash
# hooks-proof stand-in: not Claude Code. A stand-in for `claude`, for tools/hooks-proof/test.sh
# only (CC-9): run.sh runs a claude off a Mac only when HOOKS_PROOF_CLAUDE names a file that
# carries the words on the first line above.
#
# It writes each call's arguments to $STANDIN_LOG, answers --version, and otherwise plays a
# session: it reads the hooks from the --settings file, runs those whose event and matcher
# fit with inputs from $STANDIN_PAYLOADS (payloads.json, with a fresh session id, its cwd and
# a transcript under $STANDIN_STATE), in the background when the hook says async, and writes
# the debug log's Hooks: lines as the reference documents them, with one line from a hook of
# "the person's own" and one from a plugin's, both holding canaries. A -p session runs a
# turn and exits; one with the model cc-hooks-proof-no-such-model ends in StopFailure; one
# whose prompt says sleep 30, or any with STANDIN_SLOW=1, waits in its tool for a signal.
# Without -p it plays an interactive session that waits for a signal after its turn.
# SIGINT ends the turn (Interrupt) and the session; SIGTERM ends the session (SessionEnd).
set -uo pipefail

log="${STANDIN_LOG:?}"
state="${STANDIN_STATE:?}"
payloads="${STANDIN_PAYLOADS:?}"

jq -nc '$ARGS.positional' --args -- "$@" >>"$log"
if [ "${1:-}" = "--version" ]; then
  echo "9.9.999 (stand-in)"
  exit 0
fi

settings="" debug="/dev/null" print=0 model="" prompt=""
while [ "$#" -gt 0 ]; do
  case "$1" in
    --settings) settings="$2" && shift 2 ;;
    --debug-file) debug="$2" && shift 2 ;;
    -p | --print) print=1 && shift ;;
    --model) model="$2" && shift 2 ;;
    --permission-mode | --max-turns) shift 2 ;;
    --allowedTools | --mcp-config)
      shift
      while [ "$#" -gt 1 ] && [ "${1#--}" = "$1" ]; do shift; done
      ;;
    --bare)
      echo "stand-in: --bare skips the hooks" >&2
      exit 99
      ;;
    *) prompt="$1" && shift ;;
  esac
done
[ -f "$settings" ] || {
  echo "stand-in: no settings file" >&2
  exit 98
}

session="standin-CANARY-$(date +%s%N)-$$"
mkdir -p "$state/transcripts"
transcript="$state/transcripts/$session.jsonl"
: >"$transcript"

stamp() { date -u +%Y-%m-%dT%H:%M:%S.%3NZ; }
debug_line() { printf '%s [DEBUG] %s\n' "$(stamp)" "$1" >>"$debug"; }

# fire <event> <matched value or ""> <payload label>
fire() {
  local event="$1" value="$2" label="$3" count i group matcher async began took input
  local -a argv
  count="$(jq --arg e "$event" '(.hooks[$e] // []) | length' "$settings")"
  input="$(jq -c --arg l "$label" '.[$l]' "$payloads" |
    sed -e "s|{{SESSION}}|$session|g" -e "s|{{CWD}}|$PWD|g" -e "s|{{TRANSCRIPT}}|$transcript|g")"
  debug_line "Getting matching hook commands for $event with query: ${value:-none}; CANARY-DEBUG-CONVO"
  for ((i = 0; i < count; i++)); do
    group="$(jq -c --arg e "$event" --argjson i "$i" '.hooks[$e][$i]' "$settings")"
    matcher="$(jq -r '.matcher // ""' <<<"$group")"
    [ -z "$matcher" ] || [ "$matcher" = "$value" ] || continue
    mapfile -t argv < <(jq -r '.hooks[0] | .command, .args[]' <<<"$group")
    async="$(jq -r '.hooks[0].async // false' <<<"$group")"
    began="$(date +%s%3N)"
    if [ "$async" = true ]; then
      printf '%s' "$input" | "${argv[@]}" &
      took=$(($(date +%s%3N) - began))
      debug_line "Hooks: $event${value:+:$value} [${argv[*]}] moved to the background (${took}ms)"
    else
      printf '%s' "$input" | "${argv[@]}"
      local status=$?
      took=$(($(date +%s%3N) - began))
      debug_line "Hooks: $event${value:+:$value} [${argv[*]}] finished with status $status (${took}ms)"
    fi
  done
}

theirs() {
  debug_line "Hooks: Stop [/home/someone/.claude/hooks/notify.sh --token SECRET-CANARY] finished with status 0 (12ms)"
  debug_line "Hooks: PostToolUse:Write [\${CLAUDE_PLUGIN_ROOT}/scripts/fmt.sh] (plugin formatter@market) finished with status 0 (8ms)"
}

pause_pid=""
finish() { # status
  [ -z "$pause_pid" ] || kill "$pause_pid" 2>/dev/null
  fire SessionEnd other SessionEnd
  wait
  exit "$1"
}

# shellcheck disable=SC2317 # run by the trap below
on_int() {
  fire Interrupt user Interrupt
  finish 130
}
trap on_int INT
trap 'finish 143' TERM

# A wait that a signal ends at once.
pause() {
  sleep "$1" &
  pause_pid=$!
  wait "$pause_pid"
  pause_pid=""
}

fire SessionStart startup SessionStart
fire UserPromptSubmit "" UserPromptSubmit
if [ "$print" = 1 ]; then
  if [ "$model" = "cc-hooks-proof-no-such-model" ]; then
    fire StopFailure model_not_found StopFailure
    finish 1
  fi
  if [ "${STANDIN_SLOW:-0}" = 1 ] || [[ "$prompt" == *"sleep 30"* ]]; then
    pause 30
  fi
  fire PermissionRequest Write PermissionRequest
  fire PostToolUse Bash PostToolUse
  fire PostToolUseFailure Bash PostToolUseFailure
  theirs
  fire Stop "" Stop
  finish 0
fi

fire PermissionRequest Write PermissionRequest
fire Notification permission_prompt Notification:permission_prompt
fire PostToolUse Write PostToolUse
theirs
fire Stop "" Stop
fire Notification idle_prompt Notification:idle_prompt
pause 60
finish 0
