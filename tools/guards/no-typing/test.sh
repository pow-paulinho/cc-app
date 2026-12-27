#!/usr/bin/env bash
# Proves check.sh refuses each way to type into a session, one planted call at a time:
# each directory under fixtures/planted holds one, beside the file `expect` that names
# the rule it breaks, and is laid over fixtures/clean, which passes alone. Then all of
# them at once, the repository's own app/ and core/, a symbolic link, a NUL byte, the
# exceptions guard.conf keeps, and the method table against the schema's own list. Inside
# the terminal view (CC-61), a planted call of each kind that sends bytes the person did
# not type: fixtures/clean's view holds only SwiftTerm's own pass-through.
set -euo pipefail

here="$(cd "$(dirname "$0")" && pwd)"
check="$here/check.sh"
fixtures="$here/fixtures"
work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT

failures=0
refused=0

fail() {
  echo "FAIL: $*"
  failures=$((failures + 1))
}

# tree <name> [overlay...]: fixtures/clean with each overlay laid over it.
tree() {
  local root="$work/$1"
  shift
  mkdir -p "$root"
  cp -R "$fixtures/clean/." "$root/"
  local overlay
  for overlay in "$@"; do
    (cd "$overlay" && { find app core -type f 2>/dev/null || true; }) | while IFS= read -r file; do
      mkdir -p "$root/$(dirname "$file")"
      cp "$overlay/$file" "$root/$file"
    done
  done
  printf '%s' "$root"
}

# The clean tree passes.
if ! out="$("$check" "$fixtures/clean" 2>&1)"; then
  fail "refused the clean fixture:"
  echo "$out"
fi

# Each planted call alone fails, with status 1, under its rule, on its own file only.
kinds=()
for dir in "$fixtures"/planted/*/; do
  dir="${dir%/}"
  name="$(basename "$dir")"
  kinds+=("$dir")
  rule="$(cat "$dir/expect")"
  file="$(cd "$dir" && { find app core -type f 2>/dev/null || true; } | head -1)"
  status=0
  out="$("$check" "$(tree "$name" "$dir")" 2>&1)" || status=$?
  if [ "$status" -ne 1 ]; then
    fail "$name: not refused (status $status)"
    continue
  fi
  if ! grep -q "^$file:[0-9]*: $rule: " <<<"$out"; then
    fail "$name: refused, but not under $rule in $file:"
    echo "$out"
    continue
  fi
  if grep -E '^[^ ].*:[0-9]+: [a-z-]+: ' <<<"$out" | grep -v -q "^$file:"; then
    fail "$name: also refused a line the clean fixture holds:"
    echo "$out"
    continue
  fi
  refused=$((refused + 1))
done

# All of them at once: every rule is named.
status=0
out="$("$check" "$(tree all "${kinds[@]}")" 2>&1)" || status=$?
[ "$status" -eq 1 ] || fail "all planted calls together: status $status"
for dir in "${kinds[@]}"; do
  rule="$(cat "$dir/expect")"
  grep -q ": $rule: " <<<"$out" || fail "all planted calls together: no finding under $rule"
done

# Every method the table says sends input has a planted call under its rule.
while IFS=$'\t' read -r method _ input rule _; do
  case "$method" in '#'* | '') continue ;; esac
  [ "$input" = "no" ] && continue
  grep -qx "$rule" "$fixtures"/planted/*/expect || fail "$method sends input, and no fixture plants a call under $rule"
done <"$here/herdr-core-0.1.23.tsv"

# schema-check.sh passes a schema that lists the table's methods, and fails one with a
# method the table does not classify, one without a method the table has, and another version.
schema() {
  perl -e '
    my ($version, $extra, $drop) = @ARGV[0..2];
    open my $fh, "<", $ARGV[3] or die;
    my @methods = grep { $_ ne $drop } map { (split /\t/)[0] } grep { !/^#/ && /\S/ } <$fh>;
    push @methods, $extra if $extra ne "-";
    print qq({"openrpc":"1.3.2","info":{"title":"herdr-core","version":"$version"},"methods":[),
      join(",", map { qq({"name":"$_","params":[]}) } @methods), "]}\n";
  ' "$@" "$here/herdr-core-0.1.23.tsv"
}
schema 0.1.23 - - >"$work/schema-same.json"
"$here/schema-check.sh" "$work/schema-same.json" >/dev/null 2>&1 || fail "schema-check refused a schema that lists the table's methods"
schema 0.1.23 terminal.type - >"$work/schema-new.json"
"$here/schema-check.sh" "$work/schema-new.json" >/dev/null 2>&1 && fail "schema-check accepted a method the table does not classify"
schema 0.1.23 - terminal.keys >"$work/schema-fewer.json"
"$here/schema-check.sh" "$work/schema-fewer.json" >/dev/null 2>&1 && fail "schema-check accepted a schema without terminal.keys"
schema 0.1.24 - - >"$work/schema-later.json"
"$here/schema-check.sh" "$work/schema-later.json" >/dev/null 2>&1 && fail "schema-check accepted a schema for another version"

# The exception in guard.conf covers osascript in app/scripts, and nothing more.
root="$(tree scripts-other "$fixtures/planted/hc-send-command")"
"$check" "$root" >/dev/null 2>&1 && fail "app/scripts may run osascript, but not hc send"
root="$(tree scripts-osascript)"
printf '%s\n' '#!/bin/sh' 'osascript -e "tell application \"System Events\" to key code 53"' >"$root/app/scripts/menu.sh"
"$check" "$root" >/dev/null 2>&1 || fail "refused osascript in app/scripts, which guard.conf allows"
mkdir -p "$root/app/Sources/Later"
printf '%s\n' 'let menu = Process(); menu.arguments = ["osascript", "-e", "tell application \"System Events\" to key code 53"]' \
  >"$root/app/Sources/Later/Menu.swift"
"$check" "$root" >/dev/null 2>&1 && fail "allowed osascript outside app/scripts"

# CC-61: the core may name the attach the terminal view runs in the files guard.conf allows
# it in, and send nothing there; nowhere else may name it.
root="$(tree attach-automatic)"
printf '%s\n' 'export const frame = { automatic_input: true };' >>"$root/core/src/sessions/attach.ts"
"$check" "$root" >/dev/null 2>&1 && fail "core/src/sessions/attach.ts may name hc attach, but not send automatic input"
root="$(tree attach-elsewhere)"
printf '%s\n' 'const hc = "herdr-core";' 'export const argv = [hc, "attach", "--", "t1"];' >"$root/core/src/sessions/other.ts"
"$check" "$root" >/dev/null 2>&1 && fail "allowed hc attach in a file guard.conf does not name"

# CC's own terminal.attach is named in the files guard.conf lists, and refused in any other.
root="$(tree cc-method-elsewhere)"
printf '%s\n' 'export const method = "terminal.attach";' >"$root/core/src/sessions/method.ts"
"$check" "$root" >/dev/null 2>&1 && fail "allowed CC's terminal.attach in a file guard.conf does not list"

# A cc-method line names a method and one file.
root="$(tree cc-method-line)"
cp "$here/guard.conf" "$work/guard-bad.conf"
printf '%s\n' 'cc-method terminal.attach core/src/a.ts core/src/b.ts' >>"$work/guard-bad.conf"
status=0
CC_NO_TYPING_CONFIG="$work/guard-bad.conf" "$check" "$root" >/dev/null 2>&1 || status=$?
[ "$status" -eq 2 ] || fail "a cc-method line with two files: status $status, not 2"

# A file that holds a NUL byte is still read as text.
root="$(tree nul)"
mkdir -p "$root/core/src/later"
printf 'const empty = "\0";\nconst send = { method: "terminal.send" };\n' >"$root/core/src/later/nul.ts"
"$check" "$root" >/dev/null 2>&1 && fail "missed terminal.send in a file that holds a NUL byte"

# A request split over lines still counts.
root="$(tree split)"
printf '%s\n' '{"jsonrpc": "2.0", "id": 9, "method": "terminal.run",' ' "params": {"argv": ["reviewer"]}}' \
  >"$root/core/protocol/run.json"
"$check" "$root" >/dev/null 2>&1 && fail "missed a template run split over two lines"

# A symbolic link brings in code the check does not read: refused.
root="$(tree link)"
mkdir -p "$work/outside"
printf 'let request = "terminal.keys"\n' >"$work/outside/Keys.swift"
ln -s "$work/outside/Keys.swift" "$root/app/Sources/CCForMac/Keys.swift"
"$check" "$root" >/dev/null 2>&1 && fail "accepted a symbolic link under app/"

# The repository's own app/ and core/ pass.
if ! out="$("$check" 2>&1)"; then
  fail "refused the repository's own app/ and core/:"
  echo "$out"
fi

echo "$refused planted calls refused, each alone, $failures failures."
[ "$failures" -eq 0 ]
