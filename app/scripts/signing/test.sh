#!/usr/bin/env bash
# The test of app/scripts/sign-and-notarize.sh, on Linux (CC-3). It runs the script as it is, in a
# checkout of its own, with app/scripts/signing/standin.sh for every Mac command it runs (codesign,
# ditto, spctl, security, otool, plutil, file, sw_vers, uname, xcodebuild, shasum, and xcrun for
# notarytool and stapler), and a stand-in core in the app, which answers hello unless its signature
# lacks an entitlement the case says it needs.
#
# It checks that a dry run prints every command in order and needs no Mac; that each missing
# prerequisite stops the run as blocked, with exit code 3 and nothing signed; that the core is
# signed before the app, both with --timestamp and -o runtime, the core with its own identifier,
# and that nothing is ever signed with --deep; that the walk tries none and allow-jit, then a set
# only while none before it started the core, and takes the first that did; that a refusal from
# Apple fetches the log and names the fallbacks; that no secret shape reaches the log, the report or
# the terminal, and that the core starts with the app's environment and nothing else; that every
# entitlement set parses; and that the checks below fail on a run that broke the rules.
#
#   app/scripts/signing/test.sh
#
# SIGN_TEST_BASH names the bash the script runs in, bash on PATH by default: macOS runs it in its own
# bash 3.2, and SIGN_TEST_BASH=<a bash 3.2> checks it there. The test and the stand-ins keep theirs.
set -uo pipefail

here="$(cd "$(dirname "$0")" && pwd -P)"
repo="$(cd "$here/../../.." && pwd -P)"
# A folder of the test's own, marked, and removed at the end only if it holds the mark: a mktemp
# that failed must never leave another folder to remove.
work="$(mktemp -d)" || exit 1
if [ -z "$work" ] || [ ! -d "$work" ]; then
  echo "not ok - mktemp made no folder"
  exit 1
fi
work="$(cd "$work" && pwd -P)" || exit 1
mark=".sign-and-notarize-test"
: >"$work/$mark" || exit 1
home="$work/home"
tree="$home/cc-app"
bin="$work/standins"
state="$work/state"
out="$work/out"
python="$(command -v python3 || true)"
script_bash="$(command -v "${SIGN_TEST_BASH:-bash}" || true)"
if [ -z "$script_bash" ]; then
  echo "not ok - no bash at ${SIGN_TEST_BASH:-bash}"
  exit 1
fi
# The version the script will see, from that bash itself.
# shellcheck disable=SC2016
echo "# The script runs in bash $("$script_bash" -c 'echo "$BASH_VERSION"')"
failures=0

cleanup() { if [ -f "$work/$mark" ]; then rm -rf "$work"; fi; }
trap cleanup EXIT

ok() { echo "ok - $*"; }
not_ok() {
  echo "not ok - $*"
  failures=$((failures + 1))
}
check() {
  local label="$1"
  shift
  if "$@"; then ok "$label"; else not_ok "$label"; fi
}
has() { grep -qF -- "$2" "$1"; }
lacks() { ! grep -qF -- "$2" "$1"; }

if [ -z "$python" ]; then
  echo "not ok - python3 is needed, to parse the entitlement sets"
  exit 1
fi

# The stand-in core: it answers each request by its id, as the real one does, unless its signature
# has the hardened runtime and lacks an entitlement $state/core-needs names; then it dies as macOS
# kills a process for its signature, with a crash report. "slow" in core-needs: it starts without
# allow-jit, but as slowly as a core without its JIT. It writes the names in its environment down.
write_core() {
  cat >"$1" <<EOF
#!/usr/bin/env bash
state="$state"
EOF
  cat >>"$1" <<'EOF'
sig="$state/sig/$(printf '%s' "$0" | sed 's|/|%|g')"
# Less what bash sets for itself as it starts, which the real core, no bash script, never has.
env | cut -d= -f1 | grep -vxE 'PWD|OLDPWD|SHLVL|_' | LC_ALL=C sort | xargs >>"$state/core-env.log"
needs="$(cat "$state/core-needs" 2>/dev/null)"
hardened=no ents=""
if [ -f "$sig" ] && grep -q '^runtime=yes' "$sig"; then
  hardened=yes
  ents="$(sed -n 's/^entitlements=//p' "$sig")"
fi
die() {
  mkdir -p "$HOME/Library/Logs/DiagnosticReports"
  printf '%s\n' '{"app_name":"cc-core","bug_type":"309"}' '{' \
    '  "exception" : {"type":"EXC_BAD_ACCESS","signal":"SIGKILL (Code Signature Invalid)"},' \
    '  "termination" : {"namespace":"CODESIGNING","indicator":"Invalid Page"}' '}' \
    >"$HOME/Library/Logs/DiagnosticReports/cc-core-2026-12-25-100000-$$.ips"
  echo "the stand-in core: killed, as macOS kills a signature it refuses" >&2
  kill -KILL $$
}
slow=no
for need in $needs; do
  case "$need" in
    broken) die ;;
    slow) if [ "$hardened" = yes ] && ! case " $ents " in *" allow-jit "*) true ;; *) false ;; esac; then slow=yes; fi ;;
    *) if [ "$hardened" = yes ] && ! case " $ents " in *" $need "*) true ;; *) false ;; esac; then die; fi ;;
  esac
done
[ "${BUN_JSC_useJIT:-}" != 0 ] || slow=yes
[ "$slow" = no ] || sleep 0.6
exec awk '{ id = $0; sub(/.*"id":/, "", id); sub(/[,}].*/, "", id); printf "{\"id\":%s,\"result\":{\"name\":\"cc-core\",\"version\":\"0.1.0\",\"protocol\":1}}\n", id }'
EOF
  chmod +x "$1"
}

# A fresh checkout, app, stand-ins and state for each case.
fresh() {
  local name app
  [ -f "$work/$mark" ] || exit 1
  rm -rf "$home" "$bin" "$state"
  mkdir -p "$tree/app/scripts" "$tree/app/entitlements" "$bin" "$state"
  cp "$repo/app/scripts/sign-and-notarize.sh" "$tree/app/scripts/"
  cp "$repo"/app/entitlements/*.plist "$tree/app/entitlements/"
  app="$tree/app/build/CC for Mac.app"
  mkdir -p "$app/Contents/MacOS"
  printf '%s\n' '#!/usr/bin/env bash' 'exit 0' >"$app/Contents/MacOS/CCForMac"
  chmod +x "$app/Contents/MacOS/CCForMac"
  write_core "$app/Contents/MacOS/cc-core"
  # cc-hook and herdr-core, beside the core since CC-52.
  printf '%s\n' '#!/usr/bin/env bash' 'exit 0' >"$app/Contents/MacOS/cc-hook"
  printf '%s\n' '#!/usr/bin/env bash' 'echo 0.1.23' >"$app/Contents/MacOS/herdr-core"
  chmod +x "$app/Contents/MacOS/cc-hook" "$app/Contents/MacOS/herdr-core"
  echo '<plist/>' >"$app/Contents/Info.plist"
  printf '%s\n' "/build/" >"$tree/.gitignore"
  if command -v git >/dev/null 2>&1; then
    (cd "$tree" && git init -q && git add -A &&
      git -c user.name=test -c user.email=test@example.com commit -q -m "the stand-in checkout") || true
  fi
  for name in codesign ditto spctl security otool plutil file sw_vers uname xcodebuild shasum xcrun; do
    ln -s "$here/standin.sh" "$bin/$name"
  done
  echo allow-jit >"$state/core-needs"
  : >"$state/calls.log"
}
# sign <VAR=value…> [-- arguments]: the script in the stand-in checkout, in an environment of its
# own, its output in $out and its status in $status.
sign() {
  local vars=()
  while [ $# -gt 0 ] && [ "$1" != -- ]; do
    vars+=("$1")
    shift
  done
  [ $# -eq 0 ] || shift
  (cd "$tree" && env -i PATH="$bin:/usr/bin:/bin" HOME="$home" STANDIN_STATE="$state" STANDIN_PYTHON="$python" \
    ${vars[@]+"${vars[@]}"} "$script_bash" app/scripts/sign-and-notarize.sh "$@") >"$out" 2>&1
  status=$?
}
run_folder() { find "$tree/build/signing" -mindepth 1 -maxdepth 1 -type d 2>/dev/null | sort | tail -1; }
show_on_failure() {
  if [ "$failures" -gt "$1" ]; then
    echo "--- the script printed:"
    cat "$out"
    echo "--- the calls:"
    cat "$state/calls.log"
  fi
}

# The rules, read from the calls the stand-ins wrote down, or from any file of calls. With pipefail,
# a reader at the end of a pipe never stops early, as grep -q does: the writer before it would die of
# SIGPIPE, and the pipe would answer 141, the opposite of what was found (CC-58).
calls() { cat "${CALLS:-$state/calls.log}"; }
found() { grep "$@" >/dev/null; }
signings() { calls | grep -E '^codesign .*--sign'; }
first_line() { calls | grep -nF -m1 -- "$1" | cut -d: -f1; }
# The app's core is signed before the app: every signing of the app comes after the last of its core,
# and nothing is signed after the app.
core_before_app() {
  local core first last
  core="$(calls | grep -nE '^codesign .*--sign .*CC for Mac\.app/Contents/MacOS/cc-core$' | tail -1 | cut -d: -f1)"
  first="$(calls | grep -nE '^codesign .*--sign .*CC for Mac\.app$' | head -1 | cut -d: -f1)"
  last="$(calls | grep -nE '^codesign .*--sign .*CC for Mac\.app$' | tail -1 | cut -d: -f1)"
  [ -n "$core" ] && [ -n "$first" ] && [ "$core" -lt "$first" ] &&
    ! calls | sed -n "$((last + 1)),\$p" | found -E '^codesign .*--sign'
}
# herdr-core and cc-hook are signed before the app's core (CC-52), and so before the app.
nested_before_core() {
  local core herdr hook
  core="$(calls | grep -nE '^codesign .*--sign .*CC for Mac\.app/Contents/MacOS/cc-core$' | head -1 | cut -d: -f1)"
  herdr="$(calls | grep -nE '^codesign .*--sign .*CC for Mac\.app/Contents/MacOS/herdr-core$' | tail -1 | cut -d: -f1)"
  hook="$(calls | grep -nE '^codesign .*--sign .*CC for Mac\.app/Contents/MacOS/cc-hook$' | tail -1 | cut -d: -f1)"
  [ -n "$core" ] && [ -n "$herdr" ] && [ -n "$hook" ] && [ "$herdr" -lt "$core" ] && [ "$hook" -lt "$core" ]
}
# herdr-core under the app's identifier for it and no entitlements; cc-hook under its own, with the core's set.
nested_as_asked() {
  signings | grep -E '/herdr-core$' | found -- "--identifier com.commitcycle.mac.herdr-core " &&
    ! signings | grep -E '/herdr-core$' | found -e --entitlements &&
    signings | grep -E '/cc-hook$' | found -- "--identifier com.commitcycle.mac.hook .*--entitlements .*core-allow-jit\.plist"
}
never_deep() { ! calls | found -E -- '(^| )--deep( |$)'; }
every_signing_hardened() {
  local line
  [ -n "$(signings)" ] || return 1
  while IFS= read -r line; do
    case "$line" in *" --timestamp "*) ;; *) return 1 ;; esac
    case "$line" in *" -o runtime "*) ;; *) return 1 ;; esac
  done < <(signings)
}
cores_have_own_identifier() {
  local line
  while IFS= read -r line; do
    case "$line" in *" --identifier com.commitcycle.mac.core "*) ;; *) return 1 ;; esac
  done < <(signings | grep -E '/cc-core$')
}
app_signed_bare() { signings | grep -E 'CC for Mac\.app$' | found -v -e --entitlements -e --identifier; }
nothing_signed() { [ -z "$(signings)" ]; }
names_only() {
  calls | grep -E '^xcrun notarytool (submit|log|history|info|wait)' | found -v -e '--keychain-profile' && return 1
  ! calls | grep -E '^xcrun notarytool' | found -E -- '--password|--apple-id|--team-id|--key |--key-id|--issuer|(^| )-p '
}
called() { calls | found -E -- "$1"; }
not_called() { ! called "$1"; }
row_is() { grep -F "| \`$2\` |" "$1" | found -F -- "$3"; }

# --- The entitlement sets ---

echo "# The entitlement sets"
sets_parse() {
  "$python" -I - "$repo/app/entitlements" <<'PY'
import pathlib, plistlib, sys
folder = pathlib.Path(sys.argv[1])
allowed = {
    "com.apple.security.cs.allow-jit",
    "com.apple.security.cs.allow-unsigned-executable-memory",
    "com.apple.security.cs.disable-executable-page-protection",
    "com.apple.security.cs.allow-dyld-environment-variables",
    "com.apple.security.cs.disable-library-validation",
}
risky = {"com.apple.security.cs.allow-dyld-environment-variables", "com.apple.security.cs.disable-library-validation"}
files = sorted(folder.glob("core-*.plist"))
assert files, "no sets"
for path in files:
    data = plistlib.loads(path.read_bytes())
    assert isinstance(data, dict) and data, f"{path.name}: not a dictionary of entitlements"
    assert all(value is True for value in data.values()), f"{path.name}: a value that is not true"
    assert set(data) <= allowed, f"{path.name}: {set(data) - allowed}"
    assert "com.apple.security.cs.allow-jit" in data, f"{path.name}: no allow-jit"
    assert path.name.startswith("core-risk-") == bool(set(data) & risky), f"{path.name}: risk and name disagree"
    assert b"<!--" not in path.read_bytes(), f"{path.name}: a comment, which codesign would embed"
PY
}
check "every set parses as a property list of true entitlements, allow-jit in each, a risky one only in a risk- set" sets_parse
listed_sets() { sed -n '/^SETS=(/,/)/p' "$repo/app/scripts/sign-and-notarize.sh" | tr -d '()' | sed 's/SETS=//' | xargs -n1 | grep -v '^none$' | sort | xargs; }
set_files() { (cd "$repo/app/entitlements" && for f in core-*.plist; do f="${f#core-}" && echo "${f%.plist}"; done) | sort | xargs; }
sets_match() { [ "$(listed_sets)" = "$(set_files)" ]; }
check "the walk's sets, after none, are the files in app/entitlements, and no other" sets_match
walk_order() { [ "$(sed -n '/^SETS=(/,/)/p' "$repo/app/scripts/sign-and-notarize.sh" | tr -d '()' | sed 's/SETS=//' | xargs | cut -d' ' -f1-2)" = "none allow-jit" ]; }
check "the walk starts from none, then allow-jit" walk_order

# --- A dry run ---

echo "# A dry run, on Linux, with no Mac command at all"
dry() { (cd "$repo" && env -i PATH=/usr/bin:/bin HOME="$home" "$script_bash" app/scripts/sign-and-notarize.sh --dry-run "$@") >"$out" 2>&1; }
dry
status=$?
check "it exits 0" [ "$status" = 0 ]
dry_lines() { grep -n -m1 -F -- "$1" "$out" | cut -d: -f1; }
# after <line> <text>: the first line after that one holding the text.
after() { grep -n -F -- "$2" "$out" | awk -F: -v p="$1" '$1 > p { print $1; exit }'; }
dry_in_order() {
  local previous=0 line pattern
  for pattern in "\$ security find-identity -v -p codesigning" "\$ xcrun notarytool history --keychain-profile CC-for-Mac" \
    "\$ codesign --verify --strict --verbose=2" "\$ ditto " "BUN_JSC_useJIT=0" "### Set 1 of 7: none" "### Set 2 of 7: allow-jit" \
    "### Set 7 of 7: risk-bun-docs" "--identifier com.commitcycle.mac.core --timestamp -o runtime --entitlements" \
    "--timestamp -o runtime '<run folder>/CC for Mac.app'" "\$ codesign --verify --strict --verbose=2 '<run folder>/CC for Mac.app'" \
    "\$ ditto -c -k --keepParent" "\$ xcrun notarytool submit '<run folder>/CC-for-Mac-notary.zip' --keychain-profile CC-for-Mac --wait" \
    "\$ xcrun notarytool log '<submission id>'" \
    "\$ xcrun stapler staple" "\$ xcrun stapler validate" "\$ spctl -a -vvv -t execute" "CC-for-Mac.zip'"; do
    line="$(after "$previous" "$pattern")"
    if [ -z "$line" ]; then
      echo "  out of order or missing: $pattern"
      return 1
    fi
    previous="$line"
  done
}
check "it prints every command, in order: the checks, the references, the walk, the core, the app, notarytool, stapler, spctl, the zip" dry_in_order
no_deep_command() { ! grep -E '^\$ ' "$out" | found -E -- '(^| )--deep( |$)'; }
check "no command it prints has --deep" no_deep_command
dry_hello_last() { [ "$(grep -n -F "printf '%s\n' '{\"id\":1,\"method\":\"hello\"}' | env -i" "$out" | tail -1 | cut -d: -f1)" -gt "$(dry_lines "spctl -a -vvv")" ]; }
check "the core inside the stapled app answers hello after spctl" dry_hello_last
dry_runs_nothing() { [ ! -d "$repo/build/signing" ] || [ -z "$(find "$repo/build/signing" -newer "$out" -print -quit)" ]; }
check "it writes no run folder" dry_runs_nothing
dry --walk
status=$?
dry_walk_only() { [ "$status" = 0 ] && has "$out" "### Set 7 of 7" && lacks "$out" "notarytool submit"; }
check "--walk --dry-run prints the walk and no notarytool submit" dry_walk_only
dry --entitlements allow-jit
dry_one_set() { lacks "$out" "### Set" && grep -q -- "--entitlements .*core-allow-jit.plist .*CC for Mac.app/Contents/MacOS/cc-core" "$out"; }
check "--entitlements allow-jit --dry-run walks no set and signs the core with that set" dry_one_set

# --- Blocked ---

echo "# What only the owner can supply: blocked, exit 3, nothing signed"
blocked_says() { grep -E '^blocked: ' "$out" | found -F -- "$1"; }
blocked_case() {
  local label="$1" expect="$2" before="$failures"
  shift 2
  fresh
  sign "$@"
  check "$label: exit 3" [ "$status" = 3 ]
  check "$label: it says blocked: … $expect" blocked_says "$expect"
  check "$label: nothing is signed" nothing_signed
  check "$label: the report says blocked, not failed" has "$(run_folder)/report.md" "The task is blocked, not failed"
  show_on_failure "$before"
}
blocked_case "not a Mac" "this is not an Apple silicon Mac (Linux arm64)" STANDIN_OS=Linux
blocked_case "under Rosetta" "this is not an Apple silicon Mac (Darwin x86_64)" STANDIN_ARCH=x86_64
blocked_case "no notarytool" "xcrun cannot find notarytool" STANDIN_NO_TOOL=notarytool
blocked_case "no stapler" "xcrun cannot find stapler" STANDIN_NO_TOOL=stapler
blocked_case "no identity" "no Developer ID Application identity" STANDIN_IDENTITIES=none
blocked_case "only a development identity" "no Developer ID Application identity" STANDIN_IDENTITIES=development
blocked_case "a development identity named" "is not a Developer ID Application identity" \
  -- --identity "Apple Development: owner@example.com (DEV0000000)"
blocked_case "an identity that is not there" "no valid signing identity named" -- --identity "Developer ID Application: Nobody (TEAM999999)"
blocked_case "no notarytool profile" "notarytool cannot use the keychain profile \"CC-for-Mac\"" STANDIN_PROFILE=Another
blocked_case "a profile under another name" "notarytool cannot use the keychain profile \"Mine\"" -- --profile Mine
fresh
sign STANDIN_PROFILE=Another -- --walk
check "--walk needs no notarytool profile: exit 0" [ "$status" = 0 ]

# --- What a release checks first ---

echo "# --prerequisites, which app/scripts/release.sh runs before it builds (CC-53)"
fresh
rm -rf "$tree/app/build"
sign -- --prerequisites --entitlements allow-jit
check "with everything there: exit 0, and no app is needed" [ "$status" = 0 ]
checks_both() { called "^security find-identity" && called "^xcrun notarytool history"; }
check "  it checks the identity and the profile" checks_both
check "  nothing is signed" nothing_signed
check "  nothing goes to Apple" not_called "notarytool submit"
check "  the report says what was checked, and nothing signed" has "$(run_folder)/report.md" "the prerequisites are here, and nothing was signed"
check "  the line to send back names --prerequisites" grep -qE '^sign-and-notarize --prerequisites .* · exit 0$' "$out"
fresh
rm -rf "$tree/app/build"
sign STANDIN_IDENTITIES=none -- --prerequisites
check "with no identity: exit 3, blocked, and nothing signed" [ "$status" = 3 ]
check "  it says which" blocked_says "no Developer ID Application identity"
fresh
sign STANDIN_PROFILE=Another -- --prerequisites --profile Mine
check "with the profile named missing: exit 3, and it names the profile" blocked_says "notarytool cannot use the keychain profile \"Mine\""
dry --prerequisites
status=$?
dry_checks_only() { [ "$status" = 0 ] && has "$out" "security find-identity" && lacks "$out" "codesign --force" && lacks "$out" "notarytool submit"; }
check "--prerequisites --dry-run prints the checks, and no signing at all" dry_checks_only

# --- Usage ---

echo "# Usage errors: exit 64"
usage_case() {
  local label="$1" expect="$2"
  shift 2
  fresh
  sign "$@"
  check "$label: exit 64" [ "$status" = 64 ]
  check "$label: nothing is signed" nothing_signed
  if [ -n "$expect" ]; then check "$label: it says $expect" has "$out" "$expect"; fi
}
usage_case "two Developer ID identities and none named" "name one with --identity" STANDIN_IDENTITIES=two
usage_case "an entitlement set that is not there" "no entitlement set named no-such-set" -- --entitlements no-such-set
usage_case "--walk with --entitlements" "give one of them" -- --walk --entitlements allow-jit
usage_case "no app" "make-app.sh core/dist/cc-core-darwin-arm64" -- "$work/nowhere/CC for Mac.app"
usage_case "a profile with the shape of a password" "give names, never a secret" -- --profile abcd-efgh-ijkl-mnop
check "  and the value is not shown" lacks "$out" "abcd-efgh-ijkl-mnop"

# --- A full run ---

echo "# A full run: walk, sign inside out, notarize, staple, spctl, hello"
before="$failures"
fresh
# Secrets in the environment the script runs in: two with shapes the log leaves out, and one with no
# shape at all, which stays out only if the script never writes its environment anywhere.
sign CC_NOTARY_PASSWORD=wxyz-wxyz-wxyz-wxyz APPLE_ID=owner@example.com CC_SIGNING_TOKEN=Q7x9Lm2Np4Rs8Vw1Shapeless
folder="$(run_folder)"
check "it exits 0" [ "$status" = 0 ]
check "it signs the app's core before the app, and nothing after the app" core_before_app
check "it signs herdr-core and cc-hook before the core" nested_before_core
check "herdr-core with its own identifier and no entitlements, cc-hook with its own and the core's set" nested_as_asked
check "it never signs with --deep" never_deep
check "every signing has --timestamp and -o runtime" every_signing_hardened
check "every core is signed with its own identifier, com.commitcycle.mac.core" cores_have_own_identifier
check "the app is signed with no entitlements and its own identifier" app_signed_bare
check "notarytool is given the profile's name, and never a password, an Apple ID or a key" names_only
walked_two() { called "walk/none/cc-core$" && called "walk/allow-jit/cc-core$" && not_called "walk/allow-jit-unsigned-memory/"; }
check "the walk tried none, then allow-jit, and no other set" walked_two
check "the app's core is signed with allow-jit, the first set it started under" \
  called "--entitlements .*core-allow-jit\.plist .*CC for Mac\.app/Contents/MacOS/cc-core$"
in_order() {
  local previous=0 line pattern
  for pattern in "security find-identity" "xcrun notarytool history" "ditto $tree" "walk/none/cc-core" "walk/allow-jit/cc-core" \
    "codesign --force --sign $(printf '2%.0s' {1..40}) --identifier com.commitcycle.mac.core --timestamp -o runtime --entitlements" \
    "ditto -c -k --keepParent" "xcrun notarytool submit" "xcrun notarytool log" "xcrun stapler staple" "xcrun stapler validate" \
    "spctl -a -vvv -t execute" "CC-for-Mac.zip"; do
    line="$(calls | grep -n -F -- "$pattern" | awk -F: -v p="$previous" '$1 > p { print $1; exit }')"
    [ -n "$line" ] || {
      echo "  out of order or missing: $pattern"
      return 1
    }
    previous="$line"
  done
}
check "the calls come in order: identity, profile, copy, walk, core, zip, submit, log, staple, validate, spctl, zip" in_order
check "it signs with the Developer ID's SHA-1" called "--sign 2222222222222222222222222222222222222222 "
writes_all() {
  local file
  for file in signing.log walk.md report.md notary-submission.json notary-log.json CC-for-Mac.zip; do
    [ -s "$folder/$file" ] || {
      echo "  missing: $file"
      return 1
    }
  done
}
check "it writes signing.log, walk.md, report.md, the notary answer and log, and CC-for-Mac.zip" writes_all
logs_commands() { grep -q '^\$ codesign --force --sign' "$folder/signing.log" && grep -q '^→ exit 0' "$folder/signing.log"; }
check "the log holds each command and its exit status" logs_commands
tilde_slash='~'/
home_as_tilde() { lacks "$folder/signing.log" "$home" && has "$folder/signing.log" "$tilde_slash"; }
check "the log shows the home folder as ~" home_as_tilde
report_names() { has "$folder/report.md" "5e1f0c2a-0000-4000-8000-00000000cc03, Accepted" && has "$folder/report.md" "CDHash: c0ffee00"; }
check "the report names the submission, Accepted, and the CDHash" report_names
sends_back() { tail -n 1 "$out" | found "^sign-and-notarize .*core: allow-jit · notarized, stapled, Notarized Developer ID, hello answered · exit 0\$"; }
check "it prints the line to send back, ending exit 0" sends_back
walk_table() {
  row_is "$folder/walk.md" none "| 137 |" && row_is "$folder/walk.md" none "EXC_BAD_ACCESS" &&
    row_is "$folder/walk.md" allow-jit "| yes | yes | 50000 |" && row_is "$folder/walk.md" risk-bun-docs "not tried: it started under allow-jit"
}
check "the walk's table: none killed, with its crash report; allow-jit started; the rest not tried" walk_table
crash_copied() { compgen -G "$folder/walk/none/cc-core-*.ips" >/dev/null; }
check "the crash report is copied into the run folder" crash_copied
source_untouched() { ! signings | found -F -- "$tree/app/build/"; }
check "the source app is never signed" source_untouched
no_secrets() {
  local file
  for file in "$out" "$folder/signing.log" "$folder/report.md" "$folder/walk.md" "$folder/notary-submission.json"; do
    if has "$file" "abcd-efgh-ijkl-mnop" || has "$file" "wxyz-wxyz-wxyz-wxyz" || has "$file" "owner@example.com" ||
      has "$file" "Q7x9Lm2Np4Rs8Vw1Shapeless" || has "$file" "CC_SIGNING_TOKEN"; then
      echo "  a secret shape in $file"
      return 1
    fi
  done
  has "$folder/signing.log" "<password left out>" && has "$folder/signing.log" "<address left out>"
}
check "no password, Apple ID or other secret shape reaches the terminal, the log or the report" no_secrets
listings_dropped() { lacks "$folder/signing.log" "Another-Product" && lacks "$folder/signing.log" "1111111111111111111111111111111111111111"; }
check "the identity and history listings are not kept" listings_dropped
core_env_is_the_apps() {
  local line
  [ -s "$state/core-env.log" ] || return 1
  while IFS= read -r line; do
    case "$line" in "HOME PATH" | "BUN_JSC_useJIT HOME PATH" | "HOME PATH TMPDIR" | "BUN_JSC_useJIT HOME PATH TMPDIR") ;; *)
      echo "  the core started with: $line"
      return 1
      ;;
    esac
  done <"$state/core-env.log"
}
check "the core always starts with the app's environment (PATH and HOME) and nothing else, the JIT reference aside" core_env_is_the_apps
show_on_failure "$before"

# --- The walk ---

echo "# The walk"
walk_case() {
  local label="$1" needs="$2" chosen="$3" expect="$4" before="$failures"
  fresh
  echo "$needs" >"$state/core-needs"
  sign -- --walk
  folder="$(run_folder)"
  check "$label: exit $expect" [ "$status" = "$expect" ]
  if [ -n "$chosen" ]; then
    check "$label: it takes $chosen" has "$folder/walk.md" "The first set the core started under: \`$chosen\`"
  fi
  check "$label: nothing is notarized" not_called "notarytool submit"
  show_on_failure "$before"
}
walk_case "a core that needs no entitlement" "" none 0
check "  and allow-jit is still tried" called "walk/allow-jit/cc-core$"
check "  and no set after it" not_called "walk/allow-jit-unsigned-memory/"
walk_case "a core that starts without allow-jit, but slowly" "slow" none 0
jit_column() { row_is "$folder/walk.md" none "nearer JIT off" && row_is "$folder/walk.md" allow-jit "nearer JIT on"; }
check "  its time is nearer the JIT-off reference, and allow-jit's nearer the JIT-on one" jit_column
walk_case "a core that needs allow-jit" "allow-jit" allow-jit 0
walk_case "a core that needs unsigned executable memory" "allow-jit allow-unsigned-executable-memory" allow-jit-unsigned-memory 0
check "  and set 4 is not tried" not_called "walk/allow-jit-no-page-protection/"
walk_case "a core that needs disable-library-validation" "allow-jit disable-library-validation" risk-library-validation 0
says_risk() { has "$out" "a risk" && has "$folder/walk.md" "a risk"; }
check "  it says it is a risk" says_risk
walk_case "a core that needs every entitlement" \
  "allow-jit allow-unsigned-executable-memory disable-executable-page-protection allow-dyld-environment-variables disable-library-validation" \
  risk-bun-docs 0
walk_case "a core that starts under no set" "allow-jit some-entitlement-nobody-grants" "" 1
names_fallbacks() {
  has "$1" "1. bun's AOT build without a JIT" && has "$1" "2. a Node single executable application" &&
    has "$1" "3. the board client written in Swift"
}
check "  it names the fallbacks, in order: bun's AOT build without a JIT, a Node SEA, the board client in Swift" names_fallbacks "$out"
check "  every set was tried" called "walk/risk-bun-docs/cc-core$"
fresh
echo broken >"$state/core-needs"
sign -- --walk
broken_before_signing() { [ "$status" = 1 ] && has "$out" "before any signing" && nothing_signed; }
check "a core that does not answer as built fails before any signing" broken_before_signing
fresh
sign STANDIN_FAIL=codesign-sign -- --walk
refused_each_time() { [ "$status" = 1 ] && has "$out" "codesign signed no copy of the core"; }
check "a walk codesign refuses each time says so, not that the core failed" refused_each_time

# --- Failures after the walk ---

echo "# Failures: exit 1, the step named, the fallbacks named"
fail_case() {
  local label="$1" expect="$2" before="$failures"
  shift 2
  fresh
  sign "$@"
  folder="$(run_folder)"
  check "$label: exit 1" [ "$status" = 1 ]
  check "$label: it says $expect" has "$out" "$expect"
  check "$label: the report names the fallbacks" names_fallbacks "$folder/report.md"
  check "$label: no CC-for-Mac.zip for the second Mac" [ ! -e "$folder/CC-for-Mac.zip" ]
  show_on_failure "$before"
}
fail_case "Apple answers Invalid" "Apple did not accept submission 5e1f0c2a-0000-4000-8000-00000000cc03" STANDIN_NOTARY=Invalid
log_fetched() { called "^xcrun notarytool log 5e1f0c2a" && has "$folder/notary-log.json" "hardened runtime"; }
check "  the notary log is fetched, and kept" log_fetched
check "  nothing is stapled" not_called "stapler staple"
fail_case "notarytool returns no id" "notarytool returned no submission id" STANDIN_NOTARY=refused
fail_case "spctl rejects the app" "spctl rejects the app" STANDIN_SPCTL=reject
fail_case "stapler fails" "stapler did not staple the ticket" STANDIN_FAIL=stapler
fail_case "the signed app does not verify" "the app's signature does not verify" STANDIN_FAIL=codesign-verify -- --entitlements allow-jit
fail_case "a core signed with none, which needs allow-jit" "the core signed with none does not answer" -- --entitlements none
check "  --entitlements walks no set" not_called "walk/"
fresh
sign STANDIN_FAIL=codesign-verify-input
build_not_signing() {
  [ "$status" = 1 ] && has "$out" "the app as built does not verify" && has "$out" "failed before anything was signed" &&
    lacks "$out" "AOT build" && nothing_signed
}
check "an app as built that does not verify fails before signing, and names no fallback" build_not_signing

# --- Arguments by environment ---

echo "# The names, from the environment"
fresh
sign CC_SIGN_IDENTITY="Developer ID Application: Another Owner (TEAM111111)" CC_NOTARY_PROFILE=Mine STANDIN_IDENTITIES=two STANDIN_PROFILE=Mine \
  -- --entitlements allow-jit
named_by_env() { [ "$status" = 0 ] && called "--sign 3333333333333333333333333333333333333333 " && called "--keychain-profile Mine"; }
check "CC_SIGN_IDENTITY and CC_NOTARY_PROFILE name the identity and the profile" named_by_env
one_core() { [ "$(signings | grep -c "/cc-core$")" = 1 ]; }
check "--entitlements allow-jit signs one core, in the app" one_core

# --- The checks bite ---

echo "# The checks above fail on a run that broke the rules"
planted="$work/planted.log"
plant() {
  printf '%s\n' "$@" >"$planted"
}
core_line="codesign --force --sign 2222 --identifier com.commitcycle.mac.core --timestamp -o runtime --entitlements e.plist /x/CC for Mac.app/Contents/MacOS/cc-core"
app_line="codesign --force --sign 2222 --timestamp -o runtime /x/CC for Mac.app"
# on_planted <check>: the check, read from the planted calls.
on_planted() { CALLS="$planted" "$@"; }
refused_on_planted() { ! CALLS="$planted" "$@"; }
keeps_every_rule() {
  on_planted core_before_app && on_planted never_deep && on_planted every_signing_hardened &&
    on_planted cores_have_own_identifier && on_planted app_signed_bare && on_planted names_only
}
plant "$core_line" "$app_line" "xcrun notarytool submit z --keychain-profile P --wait"
check "a run that keeps the rules passes them" keeps_every_rule
plant "$app_line" "$core_line"
check "the app signed before its core is caught" refused_on_planted core_before_app
plant "$app_line" "$core_line" "$app_line"
check "the app signed before its core, then again, is caught" refused_on_planted core_before_app
plant "$core_line" "${app_line/--force/--force --deep}"
check "--deep is caught" refused_on_planted never_deep
plant "${core_line/--timestamp /}" "$app_line"
check "a signing without --timestamp is caught" refused_on_planted every_signing_hardened
plant "$core_line" "${app_line/-o runtime /}"
check "a signing without -o runtime is caught" refused_on_planted every_signing_hardened
plant "${core_line/--identifier com.commitcycle.mac.core /}" "$app_line"
check "a core signed without its own identifier is caught" refused_on_planted cores_have_own_identifier
plant "$core_line" "$app_line" "xcrun notarytool submit z --keychain-profile P --password abcd"
check "a password given to notarytool is caught" refused_on_planted names_only
herdr_line="codesign --force --sign 2222 --identifier com.commitcycle.mac.herdr-core --timestamp -o runtime /x/CC for Mac.app/Contents/MacOS/herdr-core"
hook_line="codesign --force --sign 2222 --identifier com.commitcycle.mac.hook --timestamp -o runtime --entitlements core-allow-jit.plist /x/CC for Mac.app/Contents/MacOS/cc-hook"
plant "$herdr_line" "$hook_line" "$core_line" "$app_line"
check "herdr-core and cc-hook signed before the core pass" on_planted nested_before_core
plant "$hook_line" "$core_line" "$herdr_line" "$app_line"
check "herdr-core signed after the core is caught" refused_on_planted nested_before_core
plant "${herdr_line/--timestamp/--entitlements herdr.plist --timestamp}" "$hook_line" "$core_line" "$app_line"
check "herdr-core signed with entitlements is caught" refused_on_planted nested_as_asked

echo
if [ "$failures" -gt 0 ]; then
  echo "$failures check(s) failed"
  exit 1
fi
echo "every check passed"
