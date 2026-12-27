#!/usr/bin/env bash
# Makes a release of CC for Mac from main, on the owner's Mac, in one command (CC-53): the core
# and cc-hook built for darwin-arm64, herdr-core fetched and checked against CC-8's pins by
# tools/herdr-core/fetch.ts, the app made by make-app.sh, signed with the Developer ID from the
# inside out, notarized and stapled by sign-and-notarize.sh, then zipped and checksummed into
# build/release/<version>/. It publishes nothing: no upload, no tag, no announcement. The only
# thing that leaves the Mac is the app sign-and-notarize.sh sends to Apple's notary service.
#
#   app/scripts/release.sh (--mac-check <report.md> | --no-mac-check) [options]
#
#   --mac-check <report.md>  the report.md of a run of tools/mac-check.sh --app-steps at HEAD in
#                            which every step passed; the release refuses any other report
#   --no-mac-check           go on without a Mac check, which the release's report then says
#   --identity <name>        the Developer ID Application identity: its name as security
#                            find-identity -v -p codesigning lists it, or its SHA-1; or
#                            CC_SIGN_IDENTITY; with neither, the only one this Mac user holds
#   --profile <name>         the notarytool keychain profile's name; or CC_NOTARY_PROFILE, and
#                            CC-for-Mac with neither
#   --dry-run                every command a release runs, in order. It runs none of them, on
#                            this Mac or any other, and writes nothing: it reads the checkout's
#                            files, and asks sign-and-notarize.sh --dry-run for its own commands.
#
# It takes names, never a secret: no password, key or token can be given to it, notarytool reads
# the credential from the Keychain by the profile's name, and the log leaves out the shape of a
# password, a key, a token or an email address, and shows the home folder as ~.
#
# Before it builds anything it refuses, with exit code 64 and nothing written: a tree with changes
# not committed, untracked files included; a shallow clone, whose count of commits is short; a
# HEAD that is not origin/main once main is fetched; a version core/package.json holds that
# CFBundleShortVersionString cannot carry; a version already released in build/release/, or a
# build number no greater than an earlier release's; app/entitlements/core.set naming a set
# called core-risk-*; and a --mac-check report that is not a passing --app-steps run at HEAD.
# Without --mac-check it says the release has no Mac check, and asks for --no-mac-check to go on.
# After the build it refuses versions that disagree: the core's hello, the app's Info.plist and
# the zip's must all say core/package.json's version and the count of commits at HEAD.
#
# The zip, unpacked as a person's Mac unpacks it, must hold what was signed, from the inside out:
# herdr-core, cc-hook and the core, each verifying under its own identifier with the Developer ID,
# a secure timestamp and the hardened runtime, herdr-core with no entitlements and cc-hook and the
# core with core.set's; cc-hook and the core keeping bun's __BUN segment; herdr-core answering
# with the version the pins name, cc-hook running as its contract says and the core answering
# hello; then the app, whose seal holds theirs, stapled, and accepted by Gatekeeper.
#
# Exit codes: 0, released; 1, a step failed; 3, a prerequisite is missing, and the line names it
# (an Apple silicon Mac, Xcode's command-line tools, bun 1.4.4, a Developer ID Application
# identity, the notary profile); 64, a refusal or a usage error; 129, 130 or 143, the terminal
# closing, Ctrl-C or SIGTERM, each still writing the report once there is a folder for it.
#
# build/release/<version>/, which git ignores:
#   CC-for-Mac-<version>.zip         the stapled app, zipped by ditto; there only once every step passed
#   CC-for-Mac-<version>.zip.sha256  its SHA-256, as shasum -a 256 -c reads it
#   report.md                        what to send back: the result, each step, every command with its
#                                    exit status, and the log
#   release.log                      the log as it was written, each command, its output and its exit
#   mac-check.md                     the Mac check's report, as given
#   app/                             the app as make-app.sh made it, signed ad hoc
#   signing/                         sign-and-notarize.sh's run: the signed and stapled copy, signing.log,
#                                    report.md, and what went to Apple and came back
#
# docs/releasing.md says what the owner needs first, and how to check the zip on a second Mac. It
# is written for macOS's own bash 3.2, as sign-and-notarize.sh is.
set -uo pipefail

ROOT="$(cd "$(dirname "$0")/../.." && pwd -P)"
EXIT_FAILED=1
EXIT_BLOCKED=3
EXIT_REFUSED=64
DEFAULT_PROFILE=CC-for-Mac
CORE_ID=com.commitcycle.mac.core
SET_FILE=app/entitlements/core.set
CORE=core/dist/cc-core-darwin-arm64
# cc-hook, which bun builds beside the core, where make-app.sh takes it, and herdr-core, which
# tools/herdr-core/fetch.ts fetches as CC-8's pins say (CC-52). Each is signed before the core,
# under an identifier of its own.
HOOK=core/dist/cc-hook-darwin-arm64
HOOK_ID=com.commitcycle.mac.hook
HERDR_ID=com.commitcycle.mac.herdr-core
PINS=tools/herdr-proof/pins.json
TAB="$(printf '\t')"

usage() {
  cat <<'EOF'
usage: app/scripts/release.sh (--mac-check <report.md> | --no-mac-check)
                              [--identity <name>] [--profile <name>] [--dry-run]
EOF
}
warn() { printf 'release: %s\n' "$*" >&2; }

# --- Arguments ---

IDENTITY="${CC_SIGN_IDENTITY:-}"
PROFILE="${CC_NOTARY_PROFILE:-$DEFAULT_PROFILE}"
MAC_CHECK="" NO_MAC_CHECK=0 DRY=0
while [ $# -gt 0 ]; do
  case "$1" in
    --identity | --profile | --mac-check)
      if [ $# -lt 2 ] || [ -z "$2" ]; then
        warn "$1 needs a value"
        usage >&2
        exit "$EXIT_REFUSED"
      fi
      case "$1" in
        --identity) IDENTITY="$2" ;;
        --profile) PROFILE="$2" ;;
        --mac-check) MAC_CHECK="$2" ;;
      esac
      shift
      ;;
    --no-mac-check) NO_MAC_CHECK=1 ;;
    --dry-run) DRY=1 ;;
    -h | --help)
      usage
      exit 0
      ;;
    *)
      warn "no such argument: $1"
      usage >&2
      exit "$EXIT_REFUSED"
      ;;
  esac
  shift
done
if [ -n "$MAC_CHECK" ] && [ "$NO_MAC_CHECK" = 1 ]; then
  warn "--mac-check names a report and --no-mac-check says there is none: give one of them"
  exit "$EXIT_REFUSED"
fi
case "$MAC_CHECK" in "" | /*) ;; *) MAC_CHECK="$PWD/$MAC_CHECK" ;; esac

# The shapes a log leaves out, and no name may have: an app-specific password (four groups of four
# lowercase letters, and no more, which a path such as core-risk-dyld-environment.plist also holds
# unbounded), a machine key or a poll token, a GitHub token, and a private key.
PASSWORD_SHAPE='[a-z]{4}-[a-z]{4}-[a-z]{4}-[a-z]{4}'
BOUND_BEFORE='(^|[^A-Za-z0-9-])' BOUND_AFTER='($|[^A-Za-z0-9-])'
SECRET_SHAPES="$BOUND_BEFORE$PASSWORD_SHAPE$BOUND_AFTER|(ccm|pair)_[A-Za-z0-9_-]{8,}|(gh[pousr]_|github_pat_)[A-Za-z0-9_]{16,}|PRIVATE KEY"
for value in "$IDENTITY" "$PROFILE"; do
  case "$value" in *$'\n'*)
    warn "an identity or a profile name holds a line break: give names, never a secret (the value is not shown)"
    exit "$EXIT_REFUSED"
    ;;
  esac
  if printf '%s' "$value" | grep -Eq -- "$SECRET_SHAPES"; then
    warn "an identity or a profile name has the shape of a secret: give names, never a secret (the value is not shown)"
    exit "$EXIT_REFUSED"
  fi
done

# --- What it writes ---

# The flag that makes this sed write each line as it comes, so a long step shows on the terminal
# while it runs: -u for GNU sed and newer BSD ones, -l for macOS's. GNU sed would take -l as a
# line length and eat the -E after it, so each is tried on an expression that needs -E.
LINE_BUFFERED=""
for flag in -u -l; do
  if [ "$(printf 'ab\n' | sed "$flag" -E -e 's/(a)b/\1/' 2>/dev/null)" = a ]; then
    LINE_BUFFERED="$flag"
    break
  fi
done

# The home folder as ~: a path quoted from it becomes ~/'…', which a shell still reads as the same
# path. Escaped for an extended regular expression, with # as the delimiter.
ere_escape() { printf '%s' "$1" | LC_ALL=C sed -e 's/[][\.()*+?{}^$|#]/\\&/g'; }
HOME_RULES=()
if [ -n "${HOME:-}" ] && [ "${HOME%/}" != "" ]; then
  home_ere="$(ere_escape "${HOME%/}")"
  HOME_RULES=(-e "s#'$home_ere/#~/'#g" -e "s#$home_ere#~#g")
fi

# tidy: the home folder as ~, and the shape of a machine key or a poll token, a GitHub token, a
# URL's user and password, an app-specific password, an email address (an Apple ID) and a private
# key's lines left out. LC_ALL=C: BSD sed in a UTF-8 locale stops at a byte that is not UTF-8, and
# would leave the rest as it was.
tidy() {
  LC_ALL=C sed ${LINE_BUFFERED:+"$LINE_BUFFERED"} -E \
    ${HOME_RULES[@]+"${HOME_RULES[@]}"} \
    -e 's/(ccm|pair)_[A-Za-z0-9_-]{8,}/\1_<left out>/g' \
    -e 's/(gh[pousr]_|github_pat_)[A-Za-z0-9_]{16,}/\1<left out>/g' \
    -e 's#(://)[^/@[:space:]]+@#\1<left out>@#g' \
    -e "s/$BOUND_BEFORE$PASSWORD_SHAPE$BOUND_AFTER/\\1<password left out>\\2/g" \
    -e "s/$BOUND_BEFORE$PASSWORD_SHAPE$BOUND_AFTER/\\1<password left out>\\2/g" \
    -e 's/[A-Za-z0-9._%+-]+@[A-Za-z0-9.-]+\.[A-Za-z]{2,}/<address left out>/g' \
    -e '/PRIVATE KEY/s/.*/<a line naming a private key, left out>/'
}

LOG=""
# emit <line…>: each line onto the terminal and into the log, tidied.
emit() {
  if [ -n "$LOG" ]; then
    printf '%s\n' "$@" | tidy | tee -a "$LOG"
  else
    printf '%s\n' "$@" | tidy
  fi
}
emit_stream() {
  if [ -n "$LOG" ]; then tidy | tee -a "$LOG"; else tidy; fi
}
# emit_file <file> [<lines>]: a file's text, or its last lines, as emit writes.
emit_file() {
  [ -s "$1" ] || return 0
  if [ -n "${2:-}" ]; then tail -n "$2" "$1" | emit_stream; else emit_stream <"$1"; fi
}

# shown <arg…>: a command as a person would type it, quoting only what needs it.
shown() {
  local arg line=""
  for arg in "$@"; do
    case "$arg" in
      *\'*) arg="$(printf '%q' "$arg")" ;;
      "" | *[!A-Za-z0-9_./:=@%+,~-]*) arg="'$arg'" ;;
    esac
    line="${line:+$line }$arg"
  done
  printf '%s' "$line"
}

# Every command a release runs, and its exit status, for the report.
COMMANDS=() STATUSES=()
record() {
  COMMANDS+=("$1")
  STATUSES+=("$2")
}

# run <command…>: the command, its output as it comes and its exit status, onto the terminal and
# into the log, tidied; a tidied copy of its output stays in $WORK/out. A dry run only shows it.
run() { run_as "$(shown "$@")" "$@"; }
# run_in <folder> <command…>: as run, in that folder.
run_in() {
  local dir="$1"
  shift
  run_as "(cd $(shown "$dir") && $(shown "$@"))" in_folder "$dir" "$@"
}
# run_as calls it by its name, which the linter cannot follow.
# shellcheck disable=SC2317,SC2329
in_folder() {
  local dir="$1"
  shift
  (cd "$dir" && "$@")
}
run_as() {
  local what="$1" status
  shift
  emit "\$ $what"
  [ "$DRY" = 0 ] || return 0
  : >"$WORK/out"
  "$@" </dev/null 2>&1 | tidy | tee -a "$LOG" "$WORK/out"
  status=${PIPESTATUS[0]}
  emit "→ exit $status"
  record "$what" "$status"
  return "$status"
}
# ask <command…>: a short command whose output the release reads: its output as it came stays
# in $WORK/out, its errors in $WORK/err, and both go to the log, tidied, once it ends.
ask() {
  local status
  emit "\$ $(shown "$@")"
  [ "$DRY" = 0 ] || return 0
  "$@" </dev/null >"$WORK/out" 2>"$WORK/err"
  status=$?
  emit_file "$WORK/out" 40
  emit_file "$WORK/err" 40
  emit "→ exit $status"
  record "$(shown "$@")" "$status"
  return "$status"
}
# said <extended regex>: whether the last command's output or errors match.
said() { grep -Eq -- "$1" "$WORK/out" "$WORK/err" 2>/dev/null; }
first_line() { head -n 1 "$WORK/out" 2>/dev/null | tr -d '\r'; }

# bounded <seconds> <stdin> <stdout> <stderr> <command…>: the command, killed if it outlives the
# limit, with status 124.
BOUNDED_PID=""
bounded() {
  local limit="$1" input="$2" output="$3" errors="$4" start status
  shift 4
  "$@" <"$input" >"$output" 2>"$errors" &
  BOUNDED_PID=$!
  start=$SECONDS
  while kill -0 "$BOUNDED_PID" 2>/dev/null; do
    if [ $((SECONDS - start)) -ge "$limit" ]; then
      kill -KILL "$BOUNDED_PID" 2>/dev/null
      wait "$BOUNDED_PID" 2>/dev/null
      BOUNDED_PID=""
      return 124
    fi
    sleep 0.1
  done
  wait "$BOUNDED_PID" 2>/dev/null
  status=$?
  BOUNDED_PID=""
  return "$status"
}

# hello <core>: the core answers hello, started as the app starts it, with only a fixed PATH,
# HOME and TMPDIR (CoreEnvironment). Sets HELLO_VERSION to the version it answers with.
hello() {
  local core="$1" status what
  local -a envs
  envs=(PATH=/usr/bin:/bin "HOME=$HOME")
  [ -z "${TMPDIR:-}" ] || envs+=("TMPDIR=$TMPDIR")
  what="printf '%s\n' '{\"id\":1,\"method\":\"hello\"}' | env -i $(shown "${envs[@]}" "$core")"
  HELLO_VERSION=""
  emit "\$ $what"
  [ "$DRY" = 0 ] || return 0
  bounded 30 "$WORK/hello.in" "$WORK/out" "$WORK/err" env -i "${envs[@]}" "$core"
  status=$?
  head -n 1 "$WORK/out" | cut -c1-300 | emit_stream
  emit_file "$WORK/err" 10
  [ "$status" != 124 ] || emit "(no answer within 30 s: ended)"
  emit "→ exit $status"
  record "$what" "$status"
  HELLO_VERSION="$(sed -n 's/.*"result":{"name":"cc-core","version":"\([^"]*\)".*/\1/p' "$WORK/out" | head -n 1)"
  [ "$status" = 0 ] && [ -n "$HELLO_VERSION" ]
}

# hook_runs <cc-hook>: cc-hook, started with only a fixed PATH, HOME and TMPDIR, no socket and
# nothing on its stdin, prints nothing and exits 0, as its contract says (core/src/hook/main.ts).
# A bun executable that lost its program would print bun's own help instead, and one macOS
# refuses to run would be killed.
hook_runs() {
  local hook="$1" status what
  local -a envs
  envs=(PATH=/usr/bin:/bin "HOME=$HOME")
  [ -z "${TMPDIR:-}" ] || envs+=("TMPDIR=$TMPDIR")
  what="env -i $(shown "${envs[@]}" "$hook") </dev/null"
  emit "\$ $what   # prints nothing, and exits 0"
  [ "$DRY" = 0 ] || return 0
  bounded 30 /dev/null "$WORK/out" "$WORK/err" env -i "${envs[@]}" "$hook"
  status=$?
  emit_file "$WORK/out" 10
  emit_file "$WORK/err" 10
  [ "$status" != 124 ] || emit "(still running after 30 s: ended)"
  emit "→ exit $status"
  record "$what" "$status"
  [ "$status" = 0 ] && [ ! -s "$WORK/out" ] && [ ! -s "$WORK/err" ]
}

# herdr_answers <herdr-core>: herdr-core says it is the version the pins name, as fetch.ts asks
# it, with only a fixed PATH and a HOME of the release's own.
herdr_answers() {
  local herdr="$1" status what answer
  what="env -i PATH=/usr/bin:/bin HOME='<a folder of its own>' $(shown "$herdr") --version"
  emit "\$ $what   # hc $HERDR_VERSION"
  [ "$DRY" = 0 ] || return 0
  mkdir -p "$WORK/herdr-home"
  bounded 30 /dev/null "$WORK/out" "$WORK/err" env -i PATH=/usr/bin:/bin "HOME=$WORK/herdr-home" "$herdr" --version
  status=$?
  emit_file "$WORK/out" 10
  emit_file "$WORK/err" 10
  [ "$status" != 124 ] || emit "(no answer within 30 s: ended)"
  emit "→ exit $status"
  record "$what" "$status"
  answer="$(first_line)"
  [ "$status" = 0 ] && [ "$answer" = "hc $HERDR_VERSION" ]
}

# keeps_bun <executable> <what it is>: bun keeps the program in a segment of its own, __BUN, which
# strip would take out.
keeps_bun() {
  run_as "otool -l $(shown "$1") | grep -A 3 'segname __BUN'" bun_segment "$1" ||
    failed "$2 in the zip has no __BUN segment: it was stripped, and bun's program in it is gone"
}
# keeps_bun calls it by its name, which the linter cannot follow.
# shellcheck disable=SC2317,SC2329
bun_segment() { otool -l "$1" | grep -A 3 'segname __BUN'; }

# set_keys <set>: the entitlements a set holds, sorted, on one line: none for none.
set_keys() {
  [ "$1" = none ] || grep -o 'com\.apple\.security\.[A-Za-z0-9.-]*' "app/entitlements/$1.plist" | sort -u | xargs
}
# nested_signed <executable> <identifier> <set> <what it is>: an executable inside the app in the
# zip verifies, still as it was signed, under its own identifier, with the Developer ID, a secure
# timestamp, the hardened runtime and exactly the set's entitlements.
nested_signed() {
  local file="$1" id="$2" set="$3" what="$4" want have
  run codesign --verify --strict --verbose=2 "$file" ||
    failed "$what in the zip does not verify: it was changed after it was signed, or never signed"
  ask codesign --display --entitlements - --verbose=2 "$file"
  [ "$DRY" = 0 ] || return 0
  if ! said "^Identifier=$id\$" || ! said '^CodeDirectory .*flags=0x[0-9a-f]*\([^)]*runtime' ||
    ! said '^Authority=Developer ID Application: ' || ! said '^Timestamp='; then
    failed "$what in the zip lacks its own identifier ($id), the hardened runtime, the Developer ID or the timestamp"
  fi
  want="$(set_keys "$set")"
  have="$(cat "$WORK/out" "$WORK/err" 2>/dev/null | grep -o 'com\.apple\.security\.[A-Za-z0-9.-]*' | sort -u | xargs)"
  if [ "$want" != "$have" ]; then
    if [ "$set" = none ]; then
      failed "$what in the zip carries entitlements ($have), and it carries none"
    fi
    failed "$what in the zip does not hold exactly the entitlements of $set: it holds ${have:-none}"
  fi
}

# --- Steps, results and the end ---

STEP_TITLES=() STEP_RESULTS=()
CURRENT="" OUTCOME="" WHY="" STEP_NUMBER=0
step() {
  STEP_NUMBER=$((STEP_NUMBER + 1))
  CURRENT="$STEP_NUMBER. $1"
  emit "" "## $CURRENT"
}
passed() {
  STEP_TITLES+=("$CURRENT")
  STEP_RESULTS+=("passed${1:+: $1}")
}
ended() {
  STEP_TITLES+=("$CURRENT")
  STEP_RESULTS+=("$1: $2")
  WHY="$2"
  emit "$1: $2"
}
failed() {
  ended failed "$1"
  finish "$EXIT_FAILED"
}
blocked() {
  ended blocked "$1"
  finish "$EXIT_BLOCKED"
}
refused() {
  ended refused "$1"
  finish "$EXIT_REFUSED"
}

# --- What a release refuses ---

# The set the core is signed with: one line of app/entitlements/core.set, the name of a file
# app/entitlements/<name>.plist, or none. Never a set named core-risk-*.
SET_NAME="" SET_ARG=""
the_set() {
  local lines name count
  step "The core's entitlements: the one set $SET_FILE names"
  if [ ! -f "$SET_FILE" ]; then
    refused "there is no $SET_FILE, which names the one entitlement set a release signs the core with"
  fi
  lines="$(grep -v -e '^[[:space:]]*#' -e '^[[:space:]]*$' "$SET_FILE")"
  count="$(printf '%s\n' "$lines" | grep -c .)"
  name="$(printf '%s' "$lines" | tr -d '[:space:]')"
  if [ "$count" != 1 ]; then
    refused "$SET_FILE names $count sets, and a release signs the core with one: a line with the name of a file app/entitlements/<name>.plist, or none"
  fi
  case "$name" in
    core-risk-*)
      refused "$SET_FILE names $name, a set that holds an entitlement which stays out unless the core cannot start without it: a release never signs the core with a risk; decide it in a task first (docs/proofs/signing.md, \"The risks\")"
      ;;
    none) SET_NAME=none SET_ARG=none ;;
    core-*)
      if [ ! -f "app/entitlements/$name.plist" ]; then
        refused "$SET_FILE names $name, and there is no app/entitlements/$name.plist"
      fi
      SET_NAME="$name" SET_ARG="${name#core-}"
      ;;
    *) refused "$SET_FILE names \"$name\", which is no set: the name of a file app/entitlements/core-<set>.plist, or none" ;;
  esac
  emit "The core is signed with $SET_NAME$([ "$SET_NAME" = none ] || printf ' (app/entitlements/%s.plist)' "$SET_NAME"), sign-and-notarize.sh --entitlements $SET_ARG."
  passed "$SET_NAME"
}

# The checkout: a full clone of its own, nothing that is not committed, HEAD at origin/main.
HEAD_SHA="" SHORT=""
the_checkout() {
  local status
  step "The checkout: a full clone at origin/main, with nothing that is not committed"
  if [ "$DRY" = 1 ]; then
    emit "\$ git rev-parse --show-toplevel   # this checkout, and no other" \
      "\$ git rev-parse --is-shallow-repository   # false: a shallow clone counts too few commits" \
      "\$ git status --porcelain   # nothing: no change that is not committed, and no untracked file" \
      "\$ git remote get-url origin" \
      "\$ GIT_TERMINAL_PROMPT=0 git fetch origin main" \
      "\$ git rev-parse HEAD" "\$ git rev-parse refs/remotes/origin/main   # the same commit as HEAD"
    return 0
  fi
  if ! command -v git >/dev/null 2>&1; then
    blocked "git is missing: Xcode's command-line tools include it (xcode-select --install)"
  fi
  ask git rev-parse --show-toplevel
  if [ "$(cd "$(first_line)" 2>/dev/null && pwd -P)" != "$ROOT" ]; then
    refused "$ROOT is not a git checkout of its own: a release is made from a clone of the repository"
  fi
  ask git rev-parse --is-shallow-repository
  if [ "$(first_line)" != false ]; then
    refused "this is a shallow clone, whose count of commits is short, and CFBundleVersion is that count: git fetch --unshallow, or clone the repository in full"
  fi
  ask git status --porcelain
  if [ -s "$WORK/out" ]; then
    refused "the tree has changes that are not committed, or files git does not track ($(grep -c . "$WORK/out") above): a release is made from main as it is committed; commit, stash or remove them"
  fi
  ask git remote get-url origin || refused "this clone has no remote named origin, and a release is made from main as origin holds it"
  run env GIT_TERMINAL_PROMPT=0 git fetch origin main
  status=$?
  [ "$status" = 0 ] || failed "git fetch origin main failed (exit $status): a release is made from main as origin holds it, so it fetches it first"
  ask git rev-parse HEAD || failed "git rev-parse HEAD failed"
  HEAD_SHA="$(first_line)"
  SHORT="$(printf '%s' "$HEAD_SHA" | cut -c1-7)"
  ask git rev-parse refs/remotes/origin/main || refused "origin has no main"
  if [ "$(first_line)" != "$HEAD_SHA" ]; then
    refused "HEAD is $SHORT, and origin/main is $(first_line | cut -c1-7): a release is made from main as origin holds it; git switch main and git pull --ff-only, or push what HEAD holds through a task first"
  fi
  emit "HEAD is origin/main: $HEAD_SHA."
  passed "$HEAD_SHA"
}

# The version: core/package.json's, and the count of commits at HEAD, as version.sh gives them;
# never one already released, and a build that only grows.
VERSION="" BUILD="" REL="" ZIP=""
the_version() {
  local line folder report earlier_version earlier_build re
  step "The version: core/package.json's, and the count of commits at HEAD"
  if [ "$DRY" = 1 ]; then
    emit "\$ app/scripts/version.sh   # <version> <build>: core/package.json's, and git rev-list --count HEAD" \
      "\$ grep -E '<key>CFBundle(ShortVersionString|Version)</key>' app/Info.plist   # nothing: make-app.sh writes both" \
      "\$ ls build/release/   # never a version already released, and a build greater than each earlier one's"
    return 0
  fi
  # app/Info.plist is the template make-app.sh copies, and carries no version of its own:
  # make-app.sh writes both keys from version.sh, so one written here would be a second source.
  ask grep -nE '<key>CFBundle(ShortVersionString|Version)</key>' app/Info.plist
  if [ -s "$WORK/out" ]; then
    refused "versions that disagree: app/Info.plist carries a version of its own, and the one source is core/package.json, which make-app.sh writes into the app with app/scripts/version.sh; take CFBundleShortVersionString and CFBundleVersion out of the template"
  fi
  if ! ask app/scripts/version.sh; then
    refused "app/scripts/version.sh gives no version a release can carry: $(tail -n 1 "$WORK/err" | sed 's/^version.sh: //')"
  fi
  line="$(first_line)"
  VERSION="${line%% *}" BUILD="${line#* }"
  re='^(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)\.(0|[1-9][0-9]*) [1-9][0-9]*$'
  if ! [[ $line =~ $re ]]; then
    refused "app/scripts/version.sh gives \"$line\", and a release needs <major>.<minor>.<patch> and a build greater than 0: $(tail -n 1 "$WORK/err" 2>/dev/null | sed 's/^version.sh: //')"
  fi
  REL="build/release/$VERSION" ZIP="CC-for-Mac-$VERSION.zip"
  if [ -e "$REL/$ZIP" ]; then
    refused "$REL/ already holds $ZIP: a version is released once; for the next release, raise core/package.json's version in a task, or move that folder away to make this one again"
  fi
  re='^- Version: ([0-9.]+), build ([0-9]+)'
  for folder in build/release/*/; do
    report="${folder}report.md"
    [ -f "$report" ] || continue
    compgen -G "${folder}CC-for-Mac-*.zip" >/dev/null || continue
    line="$(grep -m1 '^- Version: ' "$report")"
    [[ $line =~ $re ]] || continue
    earlier_version="${BASH_REMATCH[1]}" earlier_build="${BASH_REMATCH[2]}"
    if [ "$earlier_build" -ge "$BUILD" ]; then
      refused "versions that disagree: CFBundleVersion only grows, and ${folder%/} released $earlier_version as build $earlier_build, while HEAD's build is $BUILD"
    fi
  done
  emit "The release: $VERSION, build $BUILD, into $REL/."
  passed "$VERSION, build $BUILD"
}

# mac_check_problem <report>: why the report is not a passing run of tools/mac-check.sh
# --app-steps at HEAD, in PROBLEM; nothing when it is one. It reads report.md as
# tools/mac-check.sh's write_report writes it: the title; the line `mac-check <short sha> · … ·
# <n> passed, <n> failed, <n> skipped · exit <n>`; "- Commit: <sha> on <branch>", which ends
# ", with changes not committed" for a dirty tree; whether the steps that drive the desktop ran;
# the exit code's line; and the row of each step tools/mac-check.sh --list names at HEAD, by its
# number, name and title, whose result must be passed.
PROBLEM="" MC_PASSED=""
mac_check_problem() {
  local report="$1" line re commit branch short n=0 id title prefix row rest result
  local failed_ids="" skipped_ids="" missing="" rows summary_passed summary_failed summary_skipped summary_exit
  PROBLEM=""
  if [ ! -f "$report" ] || [ ! -r "$report" ]; then
    PROBLEM="there is no report to read at $report"
    return
  fi
  if [ "$(head -n 1 "$report")" != "# The Mac check" ]; then
    PROBLEM="$report is not a report of tools/mac-check.sh: it does not begin with \"# The Mac check\""
    return
  fi
  if [ "$(grep -c '^- Commit: ' "$report")" != 1 ]; then
    PROBLEM="the Mac check's report names no commit, or more than one"
    return
  fi
  line="$(grep '^- Commit: ' "$report")"
  re='^- Commit: ([0-9a-f]{40}) on (.+)$'
  if ! [[ $line =~ $re ]]; then
    PROBLEM="the Mac check's report names no commit a release can compare with HEAD: $(printf '%s' "$line" | cut -c1-120)"
    return
  fi
  commit="${BASH_REMATCH[1]}" branch="${BASH_REMATCH[2]}"
  case "$branch" in *", with changes not committed")
    PROBLEM="the Mac check ran on a tree with changes not committed, so what it checked is not $(printf '%s' "$commit" | cut -c1-7): run it again from a clean clone at HEAD"
    return
    ;;
  esac
  if [ "$commit" != "$HEAD_SHA" ]; then
    PROBLEM="the Mac check names another commit, $commit, and HEAD is $HEAD_SHA: run tools/mac-check.sh --app-steps at HEAD"
    return
  fi
  if ! grep -qxF -- "- The steps that drive the desktop: run, as the run was given --app-steps" "$report"; then
    PROBLEM="the Mac check is a run without --app-steps, so the steps that drive the desktop did not run: run tools/mac-check.sh --app-steps"
    return
  fi
  # Each step's row, by the number, name and title tools/mac-check.sh at HEAD gives it.
  while IFS="$TAB" read -r id _ title; do
    [ -n "$id" ] || continue
    n=$((n + 1))
    prefix="| $n | \`$id\`: ${title//|/\\|} | "
    row=""
    while IFS= read -r line; do
      case "$line" in "$prefix"*)
        row="$line"
        break
        ;;
      esac
    done <"$report"
    if [ -z "$row" ]; then
      missing="${missing:+$missing, }$id"
      continue
    fi
    rest="${row#"$prefix"}"
    result="${rest%% | *}"
    case "$result" in
      passed) ;;
      failed) failed_ids="${failed_ids:+$failed_ids, }$id" ;;
      *) skipped_ids="${skipped_ids:+$skipped_ids, }$id" ;;
    esac
  done <"$WORK/steps"
  if [ -n "$failed_ids" ]; then
    PROBLEM="the Mac check failed a step: $failed_ids${skipped_ids:+, and skipped $skipped_ids}"
    return
  fi
  if [ -n "$skipped_ids" ]; then
    PROBLEM="the Mac check skipped a step, and a skip is not a pass: $skipped_ids"
    return
  fi
  if [ -n "$missing" ] || [ "$n" = 0 ]; then
    PROBLEM="the Mac check's report lacks the row of a step tools/mac-check.sh runs at HEAD: ${missing:-every step}"
    return
  fi
  rows="$(grep -cE '^\| [0-9]+ \| `' "$report")"
  if [ "$rows" != "$n" ]; then
    PROBLEM="the Mac check's report holds $rows steps, and tools/mac-check.sh runs $n at HEAD"
    return
  fi
  # The backticks are the report's own, around the line.
  # shellcheck disable=SC2016
  re='^`mac-check ([0-9a-f]{7,40}) · .* · ([0-9]+) passed, ([0-9]+) failed, ([0-9]+) skipped · exit ([0-9]+)`$'
  line="$(sed -n '3p' "$report")"
  if ! [[ $line =~ $re ]]; then
    PROBLEM="the Mac check's report lacks the line tools/mac-check.sh ends with, of what passed, failed and was skipped"
    return
  fi
  short="${BASH_REMATCH[1]}" summary_passed="${BASH_REMATCH[2]}" summary_failed="${BASH_REMATCH[3]}"
  summary_skipped="${BASH_REMATCH[4]}" summary_exit="${BASH_REMATCH[5]}"
  if [ "${commit#"$short"}" = "$commit" ] || [ "$summary_passed" != "$n" ] || [ "$summary_failed" != 0 ] ||
    [ "$summary_skipped" != 0 ] || [ "$summary_exit" != 0 ] ||
    ! grep -qxF -- "- Exit code 0: every step passed." "$report"; then
    PROBLEM="the Mac check's rows and its summary disagree: $(printf '%s' "$line" | tr -d '`' | cut -c1-160)"
    return
  fi
  MC_PASSED="$n"
}

the_mac_check() {
  if [ "$NO_MAC_CHECK" = 1 ]; then
    step "The Mac check: none, as --no-mac-check asks"
    emit "This release has no Mac check, and its report says so."
    passed "none: --no-mac-check"
    return 0
  fi
  step "The Mac check: $MAC_CHECK"
  if [ "$DRY" = 1 ]; then
    if [ -n "$MAC_CHECK" ]; then
      emit "\$ bash tools/mac-check.sh --list   # the steps, which the report must hold, each passed" \
        "(the report is read, not run: a run of tools/mac-check.sh --app-steps at HEAD, every step passed)"
    else
      emit "(no --mac-check: a release refuses to go on without a Mac check unless given --no-mac-check)"
    fi
    return 0
  fi
  ask bash tools/mac-check.sh --list || refused "tools/mac-check.sh --list did not answer, so the report's steps cannot be read"
  cp "$WORK/out" "$WORK/steps"
  mac_check_problem "$MAC_CHECK"
  [ -z "$PROBLEM" ] || refused "$PROBLEM"
  emit "The Mac check: tools/mac-check.sh --app-steps at $HEAD_SHA, $MC_PASSED steps, each passed."
  passed "$MC_PASSED steps passed with --app-steps, at $SHORT"
}

# The release's folder, once nothing refuses: an earlier run of this version that did not end
# in a release leaves its files, which go.
REL_MADE=""
the_folder() {
  [ "$DRY" = 0 ] || return 0
  case "$VERSION" in "" | *[!0-9.]*) failed "no version to name the release's folder" ;; esac
  if [ -e "$REL" ]; then
    emit "" "$REL/ holds an earlier run of $VERSION that did not end in a release: its files go, and this run writes its own."
    rm -rf "./build/release/$VERSION"
  fi
  mkdir -p "$REL" || failed "the release's folder could not be made: $REL"
  cat "$LOG" >>"$REL/release.log" && rm -f "$LOG"
  LOG="$REL/release.log"
  REL_MADE=1
  if [ -n "$MAC_CHECK" ]; then tidy <"$MAC_CHECK" >"$REL/mac-check.md"; fi
}

# --- What only the owner can supply, and the tools ---

MACOS="" XCODE_SHORT="" SWIFT_LINE="" BUN_LINE="" IDENTITY_LINE=""
bun_pin() { sed -n 's/.*"packageManager": *"bun@\([^"]*\)".*/\1/p' core/package.json; }
signing_arguments() {
  SIGNING=()
  [ -z "$IDENTITY" ] || SIGNING+=(--identity "$IDENTITY")
  SIGNING+=(--profile "$PROFILE" --entitlements "$SET_ARG")
}
prerequisites() {
  local os arch tool pin have status
  step "What only the owner can supply, and the tools"
  signing_arguments
  if [ "$DRY" = 1 ]; then
    emit "\$ uname -s" "\$ uname -m   # Darwin and arm64: an Apple silicon Mac" \
      "\$ command -v git shasum ditto codesign otool plutil iconutil xcrun xcode-select sw_vers xcodebuild" \
      "\$ sw_vers -productVersion" "\$ xcode-select -p   # Xcode's command-line tools" "\$ xcrun --find swift" \
      "\$ xcodebuild -version" "\$ xcrun swift --version" \
      "\$ bun --version   # $(bun_pin), as core/package.json pins it" \
      "\$ $(shown app/scripts/sign-and-notarize.sh --prerequisites "${SIGNING[@]}" --out '<a folder of its own>')" \
      "  (the identity and the notary profile, as sign-and-notarize.sh checks them, and signs nothing)"
    return 0
  fi
  ask uname -s && os="$(first_line)"
  ask uname -m && arch="$(first_line)"
  if [ "${os:-}" != Darwin ] || [ "${arch:-}" != arm64 ]; then
    blocked "this is not an Apple silicon Mac (${os:-unknown} ${arch:-unknown}): a release is made on the owner's Mac, Apple silicon with macOS 13 or later, in a terminal that does not run under Rosetta"
  fi
  emit "\$ command -v git shasum ditto codesign otool plutil iconutil xcrun xcode-select sw_vers xcodebuild"
  for tool in git shasum ditto codesign otool plutil iconutil xcrun xcode-select sw_vers xcodebuild; do
    command -v "$tool" >/dev/null 2>&1 || blocked "$tool is missing: macOS and Xcode's command-line tools include it"
  done
  ask sw_vers -productVersion && MACOS="$(first_line)"
  ask xcode-select -p ||
    blocked "Xcode's command-line tools are not installed: xcode-select --install, or install Xcode 26 or 27 and select it with sudo xcode-select -s /Applications/Xcode.app"
  ask xcrun --find swift ||
    blocked "xcrun cannot find swift, which make-app.sh builds the app with: install Xcode's command-line tools (xcode-select --install), or Xcode 26 or 27"
  ask xcodebuild -version && XCODE_SHORT="$(first_line)"
  ask xcrun swift --version && SWIFT_LINE="$(cat "$WORK/out" "$WORK/err" 2>/dev/null | grep -m1 -o 'Apple Swift version.*')"
  pin="$(bun_pin)"
  if ! command -v bun >/dev/null 2>&1; then
    blocked "bun $pin is not installed, or not on PATH: curl -fsSL https://bun.sh/install | bash -s bun-v$pin, then open a new terminal"
  fi
  ask bun --version
  have="$(first_line)"
  if [ "$have" != "$pin" ]; then
    blocked "core/package.json pins bun $pin, and this Mac has bun ${have:-that does not answer}: curl -fsSL https://bun.sh/install | bash -s bun-v$pin"
  fi
  BUN_LINE="bun $have"
  run app/scripts/sign-and-notarize.sh --prerequisites "${SIGNING[@]}" --out "$WORK/prerequisites"
  status=$?
  IDENTITY_LINE="$(grep -m1 '^- The identity: ' "$WORK/prerequisites/report.md" 2>/dev/null)"
  case "$status" in
    0) ;;
    "$EXIT_BLOCKED") blocked "$(said_last blocked)" ;;
    "$EXIT_REFUSED") refused "sign-and-notarize.sh refused the identity or the profile: $(tail -n 3 "$WORK/out" | grep -v '^$' | head -n 1)" ;;
    *) failed "sign-and-notarize.sh --prerequisites answered $status" ;;
  esac
  passed "${IDENTITY_LINE#- The identity: }; the profile $PROFILE; $BUN_LINE"
}
# said_last <failed|blocked>: the last such line the last command wrote, without its word.
said_last() { grep "^$1: " "$WORK/out" 2>/dev/null | tail -n 1 | sed "s/^$1: //"; }

# --- The build ---

the_core() {
  step "Build the core and cc-hook for darwin-arm64"
  run_in core bun install --frozen-lockfile ||
    failed "bun install did not install the core's dependencies as core/bun.lock pins them"
  run_in core bun run build:darwin-arm64 || failed "bun did not build the core and cc-hook for darwin-arm64"
  [ "$DRY" = 0 ] || emit "  (core/package.json's build:darwin-arm64 compiles $CORE, and $HOOK beside it)"
  if [ "$DRY" = 0 ] && [ ! -x "$CORE" ]; then failed "bun wrote no executable at $CORE"; fi
  if [ "$DRY" = 0 ] && [ ! -x "$HOOK" ]; then failed "bun wrote no cc-hook beside the core, at $HOOK, where make-app.sh takes it"; fi
  hello "$CORE" || failed "the core as bun built it does not answer hello"
  if [ "$DRY" = 0 ] && [ "$HELLO_VERSION" != "$VERSION" ]; then
    refused "versions that disagree: core/package.json says $VERSION, and the core built from it answers hello with $HELLO_VERSION"
  fi
  hook_runs "$HOOK" || failed "cc-hook as bun built it does not run as its contract says: given no socket, it prints nothing and exits 0"
  passed "${HELLO_VERSION:+the core answers hello as cc-core $HELLO_VERSION, and cc-hook prints nothing and exits 0}"
}

# herdr-core, as CC-8's pins say: tools/herdr-core/fetch.ts fetches hc for macOS on Apple silicon
# into build/herdr-core/cache/, or takes what is there, and refuses any bytes but the pinned ones
# (the archive, the executable, its licence and notices, its version, and Herdr's Developer ID).
# make-app.sh checks the pins again before it takes it.
HERDR_VERSION="" HERDR_DIR="" HERDR_FETCHED=""
pins_version() { sed -n 's/^[[:space:]]*"version"[[:space:]]*:[[:space:]]*"\([^"]*\)".*/\1/p' "$PINS" | head -n 1; }
the_herdr_core() {
  step "Fetch herdr-core, and refuse it unless it matches CC-8's pins: tools/herdr-core/fetch.ts"
  HERDR_VERSION="$(pins_version)"
  [ -n "$HERDR_VERSION" ] || failed "$PINS names no version of herdr-core"
  HERDR_DIR="build/herdr-core/cache/hc-$HERDR_VERSION-macos-aarch64"
  run bun tools/herdr-core/fetch.ts ||
    failed "tools/herdr-core/fetch.ts did not fetch herdr-core $HERDR_VERSION as $PINS pins it: $(grep '^fetch.ts: ' "$WORK/out" 2>/dev/null | tail -n 1 | sed 's/^fetch.ts: //')"
  [ "$DRY" = 0 ] || emit "  (hc $HERDR_VERSION for macOS on Apple silicon, into $HERDR_DIR/, where make-app.sh takes it)"
  if [ "$DRY" = 0 ] && [ ! -x "$HERDR_DIR/herdr-core" ]; then
    failed "tools/herdr-core/fetch.ts passed, and left no herdr-core at $HERDR_DIR/"
  fi
  HERDR_FETCHED=1
  passed "hc $HERDR_VERSION, every check of fetch.ts passed: $HERDR_DIR/"
}

# versions_of <app> <what it is>: its Info.plist says the release's version and build, or the
# release refuses.
versions_of() {
  local plist="$1/Contents/Info.plist" what="$2" short="" build=""
  ask plutil -extract CFBundleShortVersionString raw "$plist" && short="$(first_line)"
  ask plutil -extract CFBundleVersion raw "$plist" && build="$(first_line)"
  [ "$DRY" = 0 ] || return 0
  if [ "$short" != "$VERSION" ] || [ "$build" != "$BUILD" ]; then
    refused "versions that disagree: $what carries CFBundleShortVersionString ${short:-none} and CFBundleVersion ${build:-none}, and the release is $VERSION, build $BUILD (core/package.json's version, and the count of commits at HEAD)"
  fi
}

APP_BUILT=""
the_app() {
  step "Make the app, signed ad hoc, with the version written in"
  APP_BUILT="$REL/app/CC for Mac.app"
  run app/scripts/make-app.sh "$CORE" "$REL/app" || failed "make-app.sh did not make the app"
  if [ "$DRY" = 1 ]; then
    emit "  (make-app.sh: herdr-core checked against the pins again; swift build -c release --arch arm64" \
      "  --product CCForMac; the bundle, its icons, strings and fonts; app/scripts/version.sh --write" \
      "  Contents/Info.plist; the core, cc-hook and herdr-core copied, never stripped; then codesign ad" \
      "  hoc, herdr-core, cc-hook and the core before the app)"
  fi
  if [ "$DRY" = 0 ] && [ ! -x "$APP_BUILT/Contents/MacOS/cc-core" ]; then failed "make-app.sh made no app at $APP_BUILT"; fi
  if [ "$DRY" = 0 ] && { [ ! -x "$APP_BUILT/Contents/MacOS/cc-hook" ] || [ ! -x "$APP_BUILT/Contents/MacOS/herdr-core" ]; }; then
    failed "the app make-app.sh made lacks cc-hook or herdr-core beside its core"
  fi
  versions_of "$APP_BUILT" "the app make-app.sh made"
  hello "$APP_BUILT/Contents/MacOS/cc-core" || failed "the core inside the app make-app.sh made does not answer hello"
  if [ "$DRY" = 0 ] && [ "$HELLO_VERSION" != "$VERSION" ]; then
    refused "versions that disagree: the core inside the app answers hello with $HELLO_VERSION, and the release is $VERSION"
  fi
  passed "${HELLO_VERSION:+CFBundleShortVersionString $VERSION, CFBundleVersion $BUILD, and its core answers $HELLO_VERSION}"
}

# --- Sign, notarize, staple ---

SUBMISSION_LINE="" CDHASH_LINE="" SIGNED_ZIP=""
the_signing() {
  local status
  step "Sign with the Developer ID from the inside out, notarize and staple: sign-and-notarize.sh"
  signing_arguments
  SIGNED_ZIP="$REL/signing/CC-for-Mac.zip"
  run app/scripts/sign-and-notarize.sh "${SIGNING[@]}" --out "$REL/signing" "$APP_BUILT"
  status=$?
  if [ "$DRY" = 1 ]; then
    emit "  Its own commands, as sign-and-notarize.sh --dry-run prints them:"
    app/scripts/sign-and-notarize.sh --dry-run "${SIGNING[@]}" --out "$REL/signing" "$APP_BUILT" 2>&1 |
      sed -e '/^$/d' -e 's/^/    /' | emit_stream
    return 0
  fi
  case "$status" in
    0) ;;
    "$EXIT_BLOCKED") blocked "$(said_last blocked)" ;;
    "$EXIT_REFUSED") refused "sign-and-notarize.sh refused to sign: $REL/signing/report.md says why" ;;
    129 | 130 | 143) finish "$status" ;;
    *) failed "sign-and-notarize.sh failed: $(said_last failed); $REL/signing/report.md says where" ;;
  esac
  SUBMISSION_LINE="$(grep -m1 '^- The submission: ' "$REL/signing/report.md" 2>/dev/null)"
  CDHASH_LINE="$(grep -m1 "^- The app's CDHash: " "$REL/signing/report.md" 2>/dev/null)"
  IDENTITY_LINE="$(grep -m1 '^- The identity: ' "$REL/signing/report.md" 2>/dev/null || printf '%s' "$IDENTITY_LINE")"
  [ -s "$SIGNED_ZIP" ] || failed "sign-and-notarize.sh passed, and wrote no $SIGNED_ZIP"
  passed "herdr-core with none, cc-hook and the core with $SET_NAME, then the app; ${SUBMISSION_LINE#- The submission: }"
}

# --- The zip ---

SHA=""
the_checksum() {
  step "The zip's SHA-256"
  ask shasum -a 256 "$SIGNED_ZIP" || failed "shasum could not read the zip"
  [ "$DRY" = 0 ] || return 0
  SHA="$(first_line | cut -d' ' -f1)"
  case "$SHA" in
    "" | *[!0-9a-f]*) failed "shasum gave no SHA-256: $(first_line | cut -c1-100)" ;;
  esac
  [ "${#SHA}" = 64 ] || failed "shasum gave no SHA-256: $SHA"
  passed "$SHA"
}

# The zip, unpacked by ditto as a person's Mac unpacks it, holds the app that was checked, from the
# inside out: herdr-core, cc-hook and the core, each still signed as sign-and-notarize.sh signed
# it, cc-hook and the core keeping bun's program, and each answering; then the app, whose seal
# holds theirs, its ticket stapled, Gatekeeper accepting it from a Notarized Developer ID, its
# versions the release's, and its core answering hello.
the_unpacked_zip() {
  local unpacked app macos core
  step "The zip, unpacked: the app that was checked"
  unpacked="$WORK/unpacked"
  [ "$DRY" = 0 ] || unpacked="<a folder of its own>"
  app="$unpacked/CC for Mac.app"
  macos="$app/Contents/MacOS"
  core="$macos/cc-core"
  run ditto -x -k "$SIGNED_ZIP" "$unpacked" || failed "ditto could not unpack the zip"
  if [ "$DRY" = 0 ] && [ ! -d "$app" ]; then failed "the zip holds no CC for Mac.app"; fi
  nested_signed "$macos/herdr-core" "$HERDR_ID" none herdr-core
  nested_signed "$macos/cc-hook" "$HOOK_ID" "$SET_NAME" cc-hook
  nested_signed "$core" "$CORE_ID" "$SET_NAME" "the core"
  keeps_bun "$macos/cc-hook" cc-hook
  keeps_bun "$core" "the core"
  herdr_answers "$macos/herdr-core" ||
    failed "herdr-core in the zip does not say it is hc $HERDR_VERSION, the version $PINS names"
  hook_runs "$macos/cc-hook" ||
    failed "cc-hook in the zip does not run as its contract says: given no socket, it prints nothing and exits 0"
  run codesign --verify --strict --verbose=2 "$app" ||
    failed "the app in the zip does not verify: an executable inside it is not as the app's seal holds it"
  run xcrun stapler validate "$app" || failed "the app in the zip holds no stapled ticket"
  ask spctl -a -vvv -t execute "$app"
  if [ "$DRY" = 0 ] && { ! said '(^|: )accepted' || ! said 'source=Notarized Developer ID'; }; then
    failed "spctl does not accept the app in the zip as from a Notarized Developer ID"
  fi
  versions_of "$app" "the app in the zip"
  hello "$core" || failed "the core inside the app in the zip does not answer hello"
  if [ "$DRY" = 0 ] && [ "$HELLO_VERSION" != "$VERSION" ]; then
    refused "versions that disagree: the core in the zip answers hello with $HELLO_VERSION, and the release is $VERSION"
  fi
  passed "herdr-core, cc-hook and the core are signed as they should be, inside out; herdr-core says hc $HERDR_VERSION, cc-hook runs, and the core answers ${HELLO_VERSION:-hello}; the app verifies, it is stapled, and spctl accepts it from a Notarized Developer ID"
}

# Into the release's folder: the zip, under its version's name, and its SHA-256 beside it, which
# shasum -c reads back. Nothing leaves the Mac.
the_release() {
  step "Into $REL/: the zip and its SHA-256"
  run mv "$SIGNED_ZIP" "$REL/$ZIP" || failed "the zip could not be moved into $REL/"
  emit "\$ printf '%s  %s\n' <SHA-256> $ZIP >$(shown "$REL/$ZIP.sha256")"
  if [ "$DRY" = 0 ]; then
    printf '%s  %s\n' "$SHA" "$ZIP" >"$REL/$ZIP.sha256" || failed "the SHA-256 could not be written"
  fi
  run_in "$REL" shasum -a 256 -c "$ZIP.sha256" || {
    rm -f "$REL/$ZIP" "$REL/$ZIP.sha256"
    failed "the zip does not match the SHA-256 written beside it, and both were removed"
  }
  passed "$ZIP, SHA-256 $SHA"
}

# --- The end ---

cell() {
  local text="$1"
  text="${text//|/\\|}"
  printf '%s' "${text:--}"
}

next_steps() {
  case "$OUTCOME" in
    released)
      echo "Take $ZIP to a Mac, or a macOS user, that never built the app, through a browser, and"
      echo "check it as docs/releasing.md says: shasum -a 256 -c, only the standard prompt for an app"
      echo "from the internet, spctl reports source=Notarized Developer ID, the CDHash above, and the"
      echo "core inside answers hello. Nothing was published: putting the zip where people download it"
      echo "is a decision of its own."
      ;;
    refused)
      if [ -n "$SUBMISSION_LINE" ]; then
        echo "Refused: $WHY. No zip was released."
      else
        echo "Refused: $WHY. Nothing was signed with the Developer ID, and nothing left the Mac."
      fi
      ;;
    blocked)
      echo "Blocked, not failed: $WHY."
      echo "docs/releasing.md lists what the owner supplies before a release."
      ;;
    interrupted) echo "$WHY at $CURRENT: run it again." ;;
    *)
      echo "It failed at $CURRENT: $WHY."
      echo "The log below says why; $REL/signing/report.md, when there is one, is sign-and-notarize.sh's own record."
      ;;
  esac
}

write_report() {
  local i took
  took=$((SECONDS - RUN_START))
  {
    echo "# A release of CC for Mac (CC-53)"
    echo
    echo "\`$SUMMARY\`"
    echo
    echo "- Version: ${VERSION:-not read}, build ${BUILD:-not counted} (CFBundleShortVersionString and CFBundleVersion)"
    echo "- Commit: ${HEAD_SHA:-not read}, as origin/main holds it"
    echo "- Started: $STARTED, and took $((took / 60)):$(printf '%02d' $((took % 60)))"
    echo "- Mac: macOS ${MACOS:-unknown}; ${XCODE_SHORT:-Xcode unknown}; ${SWIFT_LINE:-Swift unknown}; ${BUN_LINE:-bun unknown}"
    if [ -n "$IDENTITY_LINE" ]; then echo "$IDENTITY_LINE"; else echo "- The identity: ${IDENTITY:-not chosen}"; fi
    echo "- The notarytool profile: $PROFILE"
    echo "- The core's entitlements: ${SET_NAME:-not read}, from $SET_FILE; cc-hook's the same, and herdr-core's none"
    if [ -n "$HERDR_FETCHED" ]; then
      echo "- herdr-core: hc $HERDR_VERSION, as $PINS pins it, fetched and checked by tools/herdr-core/fetch.ts"
    else
      echo "- herdr-core: not fetched"
    fi
    if [ "$NO_MAC_CHECK" = 1 ]; then
      echo "- The Mac check: none, as --no-mac-check asked"
    else
      if [ -n "$MC_PASSED" ]; then
        echo "- The Mac check: tools/mac-check.sh --app-steps at $HEAD_SHA, $MC_PASSED steps, each passed: mac-check.md"
      else
        echo "- The Mac check: not accepted"
      fi
    fi
    [ -z "$SUBMISSION_LINE" ] || echo "$SUBMISSION_LINE"
    [ -z "$CDHASH_LINE" ] || echo "$CDHASH_LINE"
    if [ "$OUTCOME" = released ]; then echo "- The zip: $ZIP, SHA-256 $SHA"; fi
    if [ -n "$SUBMISSION_LINE" ]; then
      echo "- Nothing was published, uploaded or announced: only the app, zipped for Apple's notary service, left the Mac."
    else
      echo "- Nothing was published, uploaded or announced, and nothing went to Apple."
    fi
    echo
    echo "| Step | Result |"
    echo "|---|---|"
    for ((i = 0; i < ${#STEP_TITLES[@]}; i++)); do
      echo "| $(cell "${STEP_TITLES[$i]}") | $(cell "${STEP_RESULTS[$i]}") |"
    done
    echo
    echo "## Next"
    echo
    next_steps
    echo
    echo "## Every command, and its exit status"
    echo
    echo "| # | Command | Exit |"
    echo "|---:|---|---:|"
    for ((i = 0; i < ${#COMMANDS[@]}; i++)); do
      echo "| $((i + 1)) | \`$(cell "${COMMANDS[$i]}")\` | ${STATUSES[$i]} |"
    done
    echo
    echo "## The log"
    echo
    echo '````text'
    cat "$LOG"
    echo '````'
  } | tidy >"$REL/report.md.new" && mv "$REL/report.md.new" "$REL/report.md"
}

FINISHED="" SUMMARY=""
finish() {
  local code="$1" what mac
  [ -z "$FINISHED" ] || exit "$code"
  FINISHED=1
  if [ "$DRY" = 1 ]; then
    emit "" "A release ends by writing report.md in build/release/<version>/, and printing the line to send back." \
      "Nothing is published, uploaded or announced."
    remove_work
    exit "$code"
  fi
  case "$code" in
    0) OUTCOME=released ;;
    "$EXIT_BLOCKED") OUTCOME=blocked ;;
    "$EXIT_REFUSED") OUTCOME=refused ;;
    129 | 130 | 143) OUTCOME=interrupted ;;
    *) OUTCOME=failed ;;
  esac
  case "$OUTCOME" in
    released) what="core: $SET_NAME · herdr-core $HERDR_VERSION · notarized, stapled, Notarized Developer ID, hello answered · sha256 $SHA" ;;
    interrupted) what="$WHY at $CURRENT" ;;
    *) what="$OUTCOME at $CURRENT: $WHY" ;;
  esac
  if [ "$NO_MAC_CHECK" = 1 ]; then
    mac="no Mac check"
  elif [ -n "$MC_PASSED" ]; then
    mac="Mac check $MC_PASSED passed"
  else
    mac="Mac check not accepted"
  fi
  SUMMARY="release ${VERSION:-<version>} (build ${BUILD:-?}) · ${SHORT:-nogit} · macOS ${MACOS:-unknown} · ${XCODE_SHORT:-no Xcode} · $mac · $what · exit $code"
  SUMMARY="$(printf '%s\n' "$SUMMARY" | tidy)"
  if [ -n "$REL_MADE" ]; then write_report; fi
  emit "" "## Next"
  next_steps | emit_stream
  if [ -n "$REL_MADE" ]; then
    emit "" "The release's folder: $ROOT/$REL" "Send back $ROOT/$REL/report.md, and this line:"
  else
    emit "" "Nothing was written. The line to send back:"
  fi
  printf '%s\n' "$SUMMARY"
  [ -z "$LOG" ] || [ -z "$REL_MADE" ] || printf '%s\n' "$SUMMARY" >>"$LOG"
  remove_work
  exit "$code"
}

# The traps call it, which the linter cannot follow.
# shellcheck disable=SC2317,SC2329
on_signal() {
  [ -z "$BOUNDED_PID" ] || kill -KILL "$BOUNDED_PID" 2>/dev/null
  WHY="SIG$1 ended it"
  case "$1" in
    HUP) finish 129 ;;
    INT) finish 130 ;;
    *) finish 143 ;;
  esac
}

# --- The run ---

cd "$ROOT" || exit 1
# A folder of the run's own, removed at the end only if it holds its mark.
WORK="$(mktemp -d)" || exit 1
if [ -z "$WORK" ] || [ ! -d "$WORK" ]; then
  warn "mktemp made no folder"
  exit 1
fi
: >"$WORK/.release" || exit 1
remove_work() { if [ -f "$WORK/.release" ]; then rm -rf "$WORK"; fi; }
trap 'on_signal HUP' HUP
trap 'on_signal INT' INT
trap 'on_signal TERM' TERM
trap remove_work EXIT
printf '%s\n' '{"id":1,"method":"hello"}' >"$WORK/hello.in"
[ "$DRY" = 1 ] || LOG="$WORK/release.log"
STARTED="$(date -u '+%Y-%m-%d %H:%M:%S UTC')"
RUN_START=$SECONDS

if [ "$DRY" = 1 ]; then
  VERSION="$(sed -n 's/^[[:space:]]*"version"[[:space:]]*:[[:space:]]*"\([^"]*\)".*/\1/p' core/package.json | head -n 1)"
  VERSION="${VERSION:-<version>}" BUILD="<build>"
  REL="build/release/$VERSION" ZIP="CC-for-Mac-$VERSION.zip"
  emit "app/scripts/release.sh --dry-run: what a release does, in order. None of it runs, and nothing is written." "" \
    "  ROOT=$ROOT" \
    "  the version: $VERSION, core/package.json's; the build: the count of commits at HEAD" \
    "  the release's folder: $REL/" \
    "  the identity: ${IDENTITY:-the one Developer ID Application identity, as sign-and-notarize.sh chooses it}" \
    "  the notarytool profile: $PROFILE"
  if [ "$NO_MAC_CHECK" = 1 ]; then
    emit "  the Mac check: none, as --no-mac-check asks"
  elif [ -n "$MAC_CHECK" ]; then
    emit "  the Mac check: $MAC_CHECK"
  else
    emit "  the Mac check: none given; a release refuses without --mac-check <report.md> or --no-mac-check"
  fi
else
  emit "app/scripts/release.sh: a release of CC for Mac from main, into build/release/<version>/." \
    "Nothing is published, uploaded or announced."
  if [ -z "$MAC_CHECK" ] && [ "$NO_MAC_CHECK" = 0 ]; then
    step "The Mac check"
    refused "the release has no Mac check: give --mac-check <report.md>, the report of a run of tools/mac-check.sh --app-steps at HEAD in which every step passed, or --no-mac-check to go on without one"
  fi
fi

the_set
the_checkout
the_version
the_mac_check
the_folder
prerequisites
the_core
the_herdr_core
the_app
the_signing
the_checksum
the_unpacked_zip
the_release
finish 0
