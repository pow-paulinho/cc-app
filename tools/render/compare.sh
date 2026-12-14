#!/usr/bin/env bash
# Puts two more pictures of the canary beside each of its minimum-size pictures, in light
# and in dark, in the screens folder, and lists them in index.json under "live":
#
#   <picture>-live.png          the whole live window, the band at its top and the window's
#                               buttons included, captured here with screencapture -l, as
#                               the display shows it;
#   <picture>-cachedisplay.png  the same window drawn with cacheDisplay, as RenderScreens
#                               drew its pictures before it took them from live windows: the
#                               screen below the band only, since the buttons are not in
#                               the content view.
#
# Open the three side by side: a control the live capture shows and the cacheDisplay
# drawing misses is one cacheDisplay does not draw, which is why RenderScreens' pictures
# are live captures of their windows.
#
#   tools/render/compare.sh <RenderScreens> <screens folder>
#
# Needs jq: macOS 15 and later include it. RenderScreens itself opens the window, on its
# virtual display at 2x, and says its number (--live); nothing here asks AppleScript for
# it. If macOS refuses this process the capture, it says so and still exits 0: run it once
# on a Mac whose terminal may record the screen.
set -euo pipefail

if ! command -v jq >/dev/null 2>&1; then
  echo "compare.sh needs jq: macOS 15 and later include it; on macOS 13 and 14, brew install jq." >&2
  exit 1
fi

renderer="${1:?usage: compare.sh <RenderScreens> <screens folder>}"
screens="${2:?usage: compare.sh <RenderScreens> <screens folder>}"
if [ ! -f "$screens/index.json" ]; then
  echo "No index.json in $screens: run RenderScreens into it first." >&2
  exit 1
fi

work="$(mktemp -d)"
live=""
# RenderScreens keeps its window open for a minute: it goes when this script does,
# however this script ends.
cleanup() {
  if [ -n "$live" ]; then
    kill "$live" 2>/dev/null || true
    wait "$live" 2>/dev/null || true
  fi
  rm -rf "$work"
}
trap cleanup EXIT

# list <file> <beside> <theme> <source>: adds a picture of the canary to index.json's "live".
list() {
  local width height
  width="$(sips -g pixelWidth "$screens/$1" | awk '/pixelWidth/ { print $2 }')"
  height="$(sips -g pixelHeight "$screens/$1" | awk '/pixelHeight/ { print $2 }')"
  echo "$1: ${width}x${height} px, beside $2."
  jq --arg file "$1" --arg beside "$2" --arg theme "$3" --arg source "$4" \
    --argjson width "$width" --argjson height "$height" \
    '.live = ((.live // []) + [{file: $file, beside: $beside, screen: "canary", state: "default",
      theme: $theme, size: "minimum", pixels: {width: $width, height: $height}, source: $source}])' \
    "$screens/index.json" >"$work/index.json"
  mv "$work/index.json" "$screens/index.json"
}

for theme in light dark; do
  out="$work/$theme.out"
  "$renderer" --live canary --theme "$theme" --seconds 60 --cache-display "$screens" >"$out" 2>&1 &
  live=$!
  line=""
  for _ in $(seq 1 600); do
    line="$(grep -m1 '^window ' "$out" || true)"
    if [ -n "$line" ] || ! kill -0 "$live" 2>/dev/null; then break; fi
    sleep 0.1
  done
  if [ -z "$line" ]; then
    cat "$out" >&2
    echo "RenderScreens did not open the canary's window in $theme within 60 s." >&2
    exit 1
  fi
  number="$(echo "$line" | cut -d' ' -f2)"
  render="$(echo "$line" | cut -d' ' -f3)"
  drawn="$(grep -m1 '^cachedisplay ' "$out" | cut -d' ' -f2 || true)"
  if [ -n "$drawn" ] && [ -s "$screens/$drawn" ]; then
    list "$drawn" "$render" "$theme" "cacheDisplay of the same window, the screen below its band only, at 2x"
  else
    echo "RenderScreens drew no cacheDisplay picture of window $number ($theme)."
  fi
  capture="${render%.png}-live.png"
  if screencapture -x -o -l "$number" "$screens/$capture" 2>"$work/refusal" && [ -s "$screens/$capture" ]; then
    list "$capture" "$render" "$theme" "screencapture -l of the whole live window, band and buttons included, at the display's scale"
  else
    rm -f "$screens/$capture"
    echo "macOS refused this process a capture of window $number ($theme): $(cat "$work/refusal")"
  fi
  kill "$live" 2>/dev/null || true
  wait "$live" 2>/dev/null || true
  live=""
  echo "--- RenderScreens --live canary --theme $theme"
  cat "$out"
done
