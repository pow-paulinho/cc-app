#!/bin/sh
# Runs inside a session of the proof's scratch core (CC-8) and records whether a program
# in a session can reach the core that hosts it: what it is told, and what hc ls answers
# from in here. It only lists; it sends nothing to anything.
#
#   reach.sh <hc> <out file>
set -u
hc=$1
out=$2
{
  for name in HC_SESSION HC_TERMINAL_ID HC_TERMINAL_SOCKET HC_SOCKET; do
    eval "value=\${$name-}"
    if [ -n "$value" ]; then echo "$name is set: $value"; else echo "$name is not set"; fi
  done
  # A token, so only whether it is there.
  if [ -n "${HC_SCOPE-}" ]; then echo "HC_SCOPE is set"; else echo "HC_SCOPE is not set"; fi
  echo "--- hc ls --json, from inside a session, with only the socket it was given"
  HC_SOCKET=${HC_TERMINAL_SOCKET-} "$hc" ls --json
  echo "exit $?"
} > "$out.part" 2>&1
mv "$out.part" "$out"
exec sleep 3600
