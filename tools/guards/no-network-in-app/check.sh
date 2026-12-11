#!/usr/bin/env bash
# The app reaches CC only through its core (CC-2). This fails when any source file under
# app/Sources, in any target there now or added later, imports Network or uses
# URLSession, NSURLConnection or CFNetwork. The app opens console pages with
# NSWorkspace, which hands the address to the browser.
#
#   tools/guards/no-network-in-app/check.sh [repository root]
#
# The match is on the text, comments included: a comment that names one of these
# fails too. Say it in a README instead.
set -euo pipefail

root="${1:-$(cd "$(dirname "$0")/../../.." && pwd)}"
sources="$root/app/Sources"
if [ ! -d "$sources" ]; then
  echo "No app/Sources under $root." >&2
  exit 2
fi

# A name counts when no letter, digit or underscore touches it on the left.
before='(^|[^A-Za-z0-9_])'
imports="${before}import[[:space:]]+((class|struct|enum|protocol|func|var|let|typealias)[[:space:]]+)?(Network[A-Za-z]*|CFNetwork|FoundationNetworking)([^A-Za-z0-9_]|$)"
names="${before}(URLSession[A-Za-z]*|NSURLSession[A-Za-z]*|NSURLConnection[A-Za-z]*|CFNetwork[A-Za-z]*|CFHTTP[A-Za-z]*|CFHost[A-Za-z]*|CFNetService[A-Za-z]*|CFStreamCreatePairWithSocketToHost|NW(Connection|Listener|Browser|PathMonitor|Endpoint|Parameters|Path|ProtocolFramer)[A-Za-z]*)([^A-Za-z0-9_]|$)"

files=()
while IFS= read -r -d '' file; do
  files+=("$file")
done < <(find "$sources" -type f \( -name '*.swift' -o -name '*.m' -o -name '*.mm' -o -name '*.h' -o -name '*.c' \) -print0 | sort -z)

if [ "${#files[@]}" -eq 0 ]; then
  echo "No source files under $sources." >&2
  exit 2
fi

found="$(grep -nHE -e "$imports" -e "$names" "${files[@]}" || true)"
if [ -n "$found" ]; then
  echo "The app reaches the network only through its core. These lines reach it directly:" >&2
  printf '%s\n' "${found//$root\//}" >&2
  exit 1
fi
echo "No source under app/Sources reaches the network: ${#files[@]} files checked."
