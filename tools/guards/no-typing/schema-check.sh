#!/usr/bin/env bash
# Checks herdr-core-0.1.23.tsv against what an hc says its API is: every method the
# schema lists is in the table, the table lists none the schema lacks, and the schema
# is for the version the table names. A newer hc with a new way to type fails here
# until the table, and check.sh, say what it does.
#
#   tools/guards/no-typing/schema-check.sh <schema.json>
#
# <schema.json> is what `hc schema --json` prints (its rpc.discover answer), or
# schema/hc.openrpc.json from herdr-core's source at the same version. Take it from a
# scratch core: tools/herdr-proof/proof.ts writes one to its run directory.
set -euo pipefail

here="$(cd "$(dirname "$0")" && pwd)"
table="$here/herdr-core-0.1.23.tsv"
schema="${1:-}"
if [ -z "$schema" ] || [ ! -f "$schema" ]; then
  echo "usage: $0 <schema.json>, as \`hc schema --json\` prints it" >&2
  exit 2
fi

# perl's JSON::PP ships with perl, on macOS and on Linux.
listed="$(perl -MJSON::PP -e '
  local $/; open my $fh, "<", $ARGV[0] or die "cannot read $ARGV[0]: $!\n";
  my $doc = JSON::PP->new->decode(<$fh>);
  print "version\t", ($doc->{info}{version} // ""), "\n";
  print "method\t$_->{name}\n" for @{$doc->{methods} // []};
' "$schema")" || {
  echo "$schema is not an OpenRPC document perl can read." >&2
  exit 2
}

version="$(printf '%s\n' "$listed" | awk -F'\t' '$1 == "version" { print $2 }')"
methods="$(printf '%s\n' "$listed" | awk -F'\t' '$1 == "method" { print $2 }' | sort)"
known="$(awk -F'\t' '!/^#/ && NF { print $1 }' "$table" | sort)"

failures=0
if [ "$version" != "0.1.23" ]; then
  echo "The schema is for hc $version; the table is for hc 0.1.23. Classify the new version's methods in a table of its own." >&2
  failures=$((failures + 1))
fi
unknown="$(comm -23 <(printf '%s\n' "$methods") <(printf '%s\n' "$known"))"
if [ -n "$unknown" ]; then
  echo "The schema lists methods the table does not classify:" >&2
  printf '%s\n' "$unknown" | sed 's/^/  /' >&2
  failures=$((failures + 1))
fi
gone="$(comm -13 <(printf '%s\n' "$methods") <(printf '%s\n' "$known"))"
if [ -n "$gone" ]; then
  echo "The table lists methods the schema does not have:" >&2
  printf '%s\n' "$gone" | sed 's/^/  /' >&2
  failures=$((failures + 1))
fi
if [ "$failures" -ne 0 ]; then
  exit 1
fi
count="$(printf '%s\n' "$methods" | grep -c .)"
inputs="$(awk -F'\t' '!/^#/ && NF && $3 != "no" { print $1 }' "$table" | tr '\n' ' ')"
echo "hc $version lists $count methods, each classified. Those that can send input, which check.sh refuses (terminal.attach outside the terminal view): ${inputs% }."
