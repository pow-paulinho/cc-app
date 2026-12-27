#!/usr/bin/env bash
# The app reaches CC only through its core (CC-2). This fails when any source file under
# app/Sources, in any target there now or added later, imports Network or uses
# URLSession, NSURLConnection or CFNetwork. The one kind of address the app opens, a pull
# request or a commit on github.com (CC-41), goes to the browser through NSWorkspace.
#
#   tools/guards/no-network-in-app/check.sh [repository root]
#
# The match is on the text, comments included: a comment that names one of these
# fails too. Say it in a README instead. It reads text, not Swift: a URL handed to a
# Foundation loader such as Data(contentsOf:) names nothing here, and is not caught.
set -euo pipefail

root="${1:-$(cd "$(dirname "$0")/../../.." && pwd)}"
sources="$root/app/Sources"
if [ ! -d "$sources" ]; then
  echo "No app/Sources under $root." >&2
  exit 2
fi

# SwiftPM compiles what a symbolic link points to, which this check would not read.
links="$(find "$sources" -type l | sort)"
if [ -n "$links" ]; then
  echo "app/Sources holds symbolic links, which bring in code this check does not read:" >&2
  printf '%s\n' "${links//$root\//}" >&2
  exit 1
fi

# A name counts when no letter, digit or underscore touches it on either side.
before='(^|[^A-Za-z0-9_])'
after='([^A-Za-z0-9_]|$)'
modules='(Network[A-Za-z]*|CFNetwork|FoundationNetworking)'
# Swift's import, and Objective-C's @import, of a module or of one declaration from it.
imports="${before}import[[:space:]]+((class|struct|enum|protocol|func|var|let|typealias)[[:space:]]+)?${modules}${after}"
# C and Objective-C headers: #import <Network/Network.h>, #include <CFNetwork/CFNetwork.h>.
headers="${before}(import|include)[[:space:]]*[<\"]${modules}/"
names="${before}(URLSession[A-Za-z]*|NSURLSession[A-Za-z]*|NSURLConnection[A-Za-z]*"
names+="|CFNetwork[A-Za-z]*|CFHTTP[A-Za-z]*|CFHost[A-Za-z]*|CFNetService[A-Za-z]*|CFNetDiagnostic[A-Za-z]*|CFFTP[A-Za-z]*"
names+="|CFReadStreamCreateFor[A-Za-z]*|CF(Read|Write)StreamCreateWithFTPURL|CFStreamCreatePairWithSocket[A-Za-z]*"
# Foundation's own door to CFStreamCreatePairWithSocketToHost.
names+="|getStreamsToHost"
names+="|NW(Connection|Listener|Browser|PathMonitor|Endpoint|Parameters|Path|ProtocolFramer)[A-Za-z]*"
# Network's C API, which Swift can call once the module is imported.
names+="|nw_(connection|listener|browser|endpoint|parameters|path|protocol|framer|ws|tls|tcp|udp|ip|quic|interface"
names+="|establishment|resolver|privacy|proxy|relay|group|advertise|txt_record|data_transfer|content_context|error)[a-z_]*"
names+=")${after}"

files=()
while IFS= read -r -d '' file; do
  files+=("$file")
done < <(find "$sources" -type f \( -name '*.swift' -o -name '*.m' -o -name '*.mm' -o -name '*.h' -o -name '*.c' \
  -o -name '*.cc' -o -name '*.cpp' -o -name '*.cxx' -o -name '*.hh' -o -name '*.hpp' -o -name '*.hxx' \) -print0 | sort -z)

if [ "${#files[@]}" -eq 0 ]; then
  echo "No source files under $sources." >&2
  exit 2
fi

# -a: a file holding a NUL byte is still read as text. GNU grep would otherwise only
# say on stderr that a "binary file matches", and print nothing here.
status=0
found="$(grep -anHE -e "$imports" -e "$headers" -e "$names" "${files[@]}")" || status=$?
if [ "$status" -gt 1 ]; then
  echo "grep could not read the sources (status $status)." >&2
  exit 2
fi

# An import that a line break or a comment splits from its module still compiles, and
# the line-by-line match above does not see it.
status=0
split="$(perl -0777 -ne '
  while (/(?<![A-Za-z0-9_])import(?:\s|\/\*.*?\*\/|\/\/[^\n]*\n)+(?:(?:class|struct|enum|protocol|func|var|let|typealias)(?:\s|\/\*.*?\*\/|\/\/[^\n]*\n)+)?(?:Network[A-Za-z]*|CFNetwork|FoundationNetworking)(?![A-Za-z0-9_])/sg) {
    next unless $& =~ m{\n|/\*|//};
    my $line = 1 + (substr($_, 0, $-[0]) =~ tr/\n//);
    print "$ARGV:$line: an import of a network module, split across lines or by a comment\n";
  }
' "${files[@]}")" || status=$?
if [ "$status" -ne 0 ]; then
  echo "perl could not read the sources (status $status)." >&2
  exit 2
fi

if [ -n "$found" ] || [ -n "$split" ]; then
  echo "The app reaches the network only through its core. These lines reach it directly:" >&2
  [ -z "$found" ] || printf '%s\n' "${found//$root\//}" >&2
  [ -z "$split" ] || printf '%s\n' "${split//$root\//}" >&2
  exit 1
fi
echo "No source under app/Sources reaches the network: ${#files[@]} files checked."
