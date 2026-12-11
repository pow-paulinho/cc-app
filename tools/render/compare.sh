#!/usr/bin/env bash
# Captures the canary's live window, in light and in dark, with screencapture, and puts
# each capture beside the picture RenderScreens drew of the same state, theme and size,
# in the screens folder, listing both in index.json under "live". Open the two side by
# side: a control the capture shows and the picture misses is one cacheDisplay did not
# draw. The capture has the window's title bar; the picture is its content only.
#
#   tools/render/compare.sh <RenderScreens> <screens folder>
#
# RenderScreens itself opens the window and says its number (--live); nothing here asks
# AppleScript for it. If macOS refuses this process the capture, it says so and still
# exits 0: run it once on a Mac whose terminal may record the screen.
set -euo pipefail

renderer="${1:?usage: compare.sh <RenderScreens> <screens folder>}"
screens="${2:?usage: compare.sh <RenderScreens> <screens folder>}"
if [ ! -f "$screens/index.json" ]; then
  echo "No index.json in $screens: run RenderScreens into it first." >&2
  exit 1
fi

work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT

for theme in light dark; do
  out="$work/$theme.out"
  "$renderer" --live canary --theme "$theme" --seconds 60 >"$out" 2>&1 &
  live=$!
  line=""
  for _ in $(seq 1 300); do
    line="$(grep -m1 '^window ' "$out" || true)"
    if [ -n "$line" ] || ! kill -0 "$live" 2>/dev/null; then break; fi
    sleep 0.1
  done
  if [ -z "$line" ]; then
    kill "$live" 2>/dev/null || true
    cat "$out" >&2
    echo "RenderScreens did not open the canary's window in $theme within 30 s." >&2
    exit 1
  fi
  number="$(echo "$line" | cut -d' ' -f2)"
  render="$(echo "$line" | cut -d' ' -f3)"
  capture="${render%.png}-live.png"
  if screencapture -x -o -l "$number" "$screens/$capture" 2>"$work/refusal" && [ -s "$screens/$capture" ]; then
    width="$(sips -g pixelWidth "$screens/$capture" | awk '/pixelWidth/ { print $2 }')"
    height="$(sips -g pixelHeight "$screens/$capture" | awk '/pixelHeight/ { print $2 }')"
    echo "Captured window $number as $capture, ${width}x${height} px, beside $render."
    jq --arg file "$capture" --arg beside "$render" --arg theme "$theme" \
      --argjson width "$width" --argjson height "$height" \
      '.live = ((.live // []) + [{file: $file, beside: $beside, screen: "canary", state: "default",
        theme: $theme, size: "minimum", pixels: {width: $width, height: $height},
        source: "screencapture -l of the live window, title bar included, at the scale of the display"}])' \
      "$screens/index.json" >"$work/index.json"
    mv "$work/index.json" "$screens/index.json"
  else
    rm -f "$screens/$capture"
    echo "macOS refused this process a capture of window $number ($theme): $(cat "$work/refusal")"
  fi
  kill "$live" 2>/dev/null || true
  wait "$live" 2>/dev/null || true
  echo "--- RenderScreens --live canary --theme $theme"
  cat "$out"
done
