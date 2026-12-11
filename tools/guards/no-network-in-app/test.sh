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
  "let stream = CFReadStreamCreateForHTTPRequest(nil, message)"
  "let stream = CFReadStreamCreateForStreamedHTTPRequest(nil, message, body)"
  "let stream = CFReadStreamCreateWithFTPURL(nil, url)"
  "let stream = CFWriteStreamCreateWithFTPURL(nil, url)"
  "CFStreamCreatePairWithSocketToHost(nil, host, 443, &input, &output)"
  "CFStreamCreatePairWithSocket(nil, socket, &input, &output)"
  "CFStreamCreatePairWithSocketToCFHost(nil, host, 443, &input, &output)"
  "let host = CFHostCreateWithName(nil, name).takeRetainedValue()"
  "let diagnostic = CFNetDiagnosticCreateWithURL(nil, url)"
  "let listing = CFFTPCreateParsedResourceListing(nil, buffer, length, &parsed)"
  "let service = CFNetServiceCreate(nil, domain, type, name, 0)"
  "Stream.getStreamsToHost(withName: host, port: 443, inputStream: &input, outputStream: &output)"
  "let connection = nw_connection_create(endpoint, parameters)"
  "let parameters = nw_parameters_create_secure_tcp(tls, tcp)"
  "let monitor = nw_path_monitor_create()"
  "import struct Network.NWEndpoint"
)
for index in "${!cases[@]}"; do
  line="${cases[$index]}"
  refused "$line" "$(tree "case-$index" "SomeTargetLater/Deep/Planted.swift" "$line")"
done

# Objective-C, C and C++ in a target count too, and so do their headers.
refused "NSURLSession in an Objective-C file" \
  "$(tree objc "Bridge/Fetch.m" "NSURLSession *session = [NSURLSession sharedSession];")"
refused "#import <Network/Network.h>" "$(tree objc-header "Bridge/Path.m" "#import <Network/Network.h>")"
refused "@import Network" "$(tree objc-module "Bridge/Module.m" "@import Network;")"
refused "#include <CFNetwork/CFNetwork.h>" "$(tree c-header "Bridge/Host.c" "#include <CFNetwork/CFNetwork.h>")"
refused "#include \"Network/Network.h\"" "$(tree c-quoted "Bridge/Quoted.h" "#include \"Network/Network.h\"")"
refused "CFHTTP in a C++ file" \
  "$(tree cpp "Bridge/Fetch.cpp" "auto message = CFHTTPMessageCreateRequest(nullptr, method, url, kCFHTTPVersion1_1);")"
refused "NWConnection in an Objective-C++ header" "$(tree hpp "Bridge/Fetch.hpp" "nw_connection_t connection;")"

# An import split from its module by a line break or a comment still compiles.
refused "import, a line break, Network" "$(tree split-line "SomeTargetLater/Split.swift" "$(printf 'import\nNetwork')")"
refused "import, a comment, Network" "$(tree split-comment "SomeTargetLater/Comment.swift" "import /* the path monitor */ Network")"
refused "import, a line comment, Network" \
  "$(tree split-line-comment "SomeTargetLater/LineComment.swift" "$(printf 'import // the path monitor\nNetwork')")"
refused "import struct, a line break, Network.NWConnection" \
  "$(tree split-kind "SomeTargetLater/Kind.swift" "$(printf 'import struct\nNetwork.NWConnection')")"

# A NUL byte makes grep call a file binary; it is still read as text.
root="$(tree nul "SomeTargetLater/Nul.swift" "let session = URLSession.shared")"
printf 'let empty = "\0"\nlet session = URLSession.shared\n' > "$root/app/Sources/SomeTargetLater/Nul.swift"
refused "URLSession in a file that holds a NUL byte" "$root"

# SwiftPM compiles what a symbolic link points to, so a link is refused.
root="$(tree link-file "CCForMac/Words.swift" "let words = 1")"
mkdir -p "$work/outside"
printf 'import Network\n' > "$work/outside/Fetch.swift"
ln -s "$work/outside/Fetch.swift" "$root/app/Sources/CCForMac/Fetch.swift"
refused "a symbolic link to a file outside app/Sources" "$root"
root="$(tree link-directory "CCForMac/Words.swift" "let words = 1")"
ln -s "$work/outside" "$root/app/Sources/Linked"
refused "a symbolic link to a directory outside app/Sources" "$root"

# Names that only look alike pass.
root="$(tree clean "CCForMac/Words.swift" "let networkName = \"pow/cc-app\"; let isURLSessionLike = false; let myNWConnection = 0")"
printf '%s\n' '#if canImport(Network)' '#endif' 'let reimport = networkName' '// This target imports Networking words only.' \
  'let my_nw_connection = 0' >> "$root/app/Sources/CCForMac/Words.swift"
if ! out="$("$check" "$root" 2>&1)"; then
  echo "Refused a clean tree:"
  echo "$out"
  failures=$((failures + 1))
fi

echo "$refused planted cases refused, $failures failures."
[ "$failures" -eq 0 ]
