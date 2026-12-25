#!/bin/sh
# Stands in for CC for Mac in the proof's "app quit" and "app killed" cases (CC-8). Like the
# app, it starts the core, starts a session in it, and shows that session: the harness runs
# it, so that quitting or killing what the harness runs leaves the core and the session on
# their own. It runs in the scratch core's environment, which the proof gives it.
#
#   app-stand-in.sh <hc> <name> <replay.sh> <parts dir> <renderer> <go file> <cwd> <out dir>
set -eu
hc=$1
name=$2
replay=$3
parts=$4
renderer=$5
go=$6
cwd=$7
out=$8
echo $$ > "$out/app.pid"
"$hc" server start --json > "$out/server-start.json"
"$hc" run --bg --keep --no-parent --json --name "$name" --cwd "$cwd" -- /bin/sh "$replay" "$parts" "$renderer" "$go" > "$out/run.json"
# The app shows a session once it has drawn: here, once the first part has.
tries=0
until "$hc" read "$name" 2> /dev/null | grep -q "part one drawn"; do
  tries=$((tries + 1))
  if [ "$tries" -gt 150 ]; then
    echo "app-stand-in.sh: $name never drew its first part" >&2
    exit 1
  fi
  sleep 0.1
done
# Shown as the proof shows every session: an observer whose input is a pipe, so that its
# first output is the screen (see attachCommand in lib/hc.ts).
sleep 86399 | exec "$hc" attach --observe "$name"
