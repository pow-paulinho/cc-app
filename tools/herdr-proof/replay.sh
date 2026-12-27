#!/bin/sh
# A session of the proof (CC-8). It plays the first part of a replay, waits until the proof
# asks for the second, plays it, then sleeps under the same process id, so that whether
# it survived can be told by that id. It reads nothing and runs nothing else.
#
#   replay.sh <parts dir> <fullscreen|classic> <go file>
set -eu
parts=$1
renderer=$2
go=$3
case $renderer in
  fullscreen | classic) ;;
  *) echo "replay.sh: no such renderer: $renderer" >&2; exit 2 ;;
esac
# Nothing types here; if anything did, it would not show.
stty -echo -icanon 2>/dev/null || true
cat "$parts/$renderer.one"
while [ ! -e "$go" ]; do
  sleep 0.2
done
cat "$parts/$renderer.two"
exec sleep 604800
