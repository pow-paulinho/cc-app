#!/usr/bin/env bash
# Plants each thing check.sh must refuse in a tree of its own, in a target the app does
# not have yet, and checks that check.sh fails on it; and that it passes a clean tree.
set -euo pipefail

check="$(cd "$(dirname "$0")" && pwd)/check.sh"
work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT

# tree <name> <file> <line>: a tree whose only finding, if any, is <line> in <file>.
tree() {
  local root="$work/$1"
  mkdir -p "$root/app/Sources/CCForMac" "$(dirname "$root/app/Sources/$2")"
  printf 'import AppKit\nimport Foundation\n\nNSWorkspace.shared.open(URL(string: "https://dash.commitcycle.com")!)\n' \
    > "$root/app/Sources/CCForMac/Clean.swift"
  printf '%s\n' "$3" > "$root/app/Sources/$2"
  printf '%s' "$root"
}

failures=0
refused=0

# refused <what> <root>: check.sh must fail with status 1, which means it found the line.
refused() {
  local status=0
  "$check" "$2" >/dev/null 2>&1 || status=$?
  if [ "$status" -eq 1 ]; then
    refused=$((refused + 1))
  else
    echo "NOT refused (status $status): $1"
    failures=$((failures + 1))
  fi
}
cases=(
  "import Network"
  "@preconcurrency import Network"
  "import NetworkExtension"
  "import CFNetwork"
  "import FoundationNetworking"
  "import class Foundation.URLSession"
  "let data = try await URLSession.shared.data(from: url)"
  "final class Delegate: NSObject, URLSessionDataDelegate {}"
  "let configuration = URLSessionConfiguration.ephemeral"
  "let connection = NSURLConnection(request: request, delegate: nil)"
  "let message = CFHTTPMessageCreateRequest(nil, method, url, kCFHTTPVersion1_1)"
  "let connection = NWConnection(host: \"dash.commitcycle.com\", port: 443, using: .tls)"
  "let monitor = NWPathMonitor()"
  "// URLSession would be simpler here."
)
for index in "${!cases[@]}"; do
  line="${cases[$index]}"
  refused "$line" "$(tree "case-$index" "SomeTargetLater/Deep/Planted.swift" "$line")"
done

# Objective-C in a target counts too.
refused "NSURLSession in an Objective-C file" \
  "$(tree objc "Bridge/Fetch.m" "NSURLSession *session = [NSURLSession sharedSession];")"

# Names that only look alike pass.
root="$(tree clean "CCForMac/Words.swift" "let networkName = \"pow/cc-app\"; let isURLSessionLike = false; let myNWConnection = 0")"
if ! out="$("$check" "$root" 2>&1)"; then
  echo "Refused a clean tree:"
  echo "$out"
  failures=$((failures + 1))
fi

echo "$refused planted cases refused, $failures failures."
[ "$failures" -eq 0 ]
