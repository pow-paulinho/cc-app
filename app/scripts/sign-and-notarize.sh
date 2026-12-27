#!/usr/bin/env bash
# Signs CC for Mac with a Developer ID, from the inside out, has Apple notarize it, staples the
# ticket, and checks that Gatekeeper accepts it and that the core inside still answers (CC-3). It
# runs on the owner's Mac, by hand, and never in CI. It signs a copy of the app
# app/scripts/make-app.sh built, and leaves that one as it is.
#
#   app/scripts/sign-and-notarize.sh [options] [<path to CC for Mac.app>]
#
#   --identity <name>     the Developer ID Application identity to sign with: its name as
#                         security find-identity -v -p codesigning lists it, or its SHA-1; or
#                         CC_SIGN_IDENTITY. With neither, the one Developer ID Application identity
#                         this Mac user's keychains hold.
#   --profile <name>      the notarytool keychain profile: the name xcrun notarytool
#                         store-credentials saved the credential under; or CC_NOTARY_PROFILE, and
#                         CC-for-Mac with neither.
#   --entitlements <set>  sign the core with this set, none or one of app/entitlements/core-*.plist,
#                         and walk no other. Without it, the run walks the sets first and signs the
#                         core with the first one it starts under.
#   --walk                the walk alone: a copy of the core signed with each set in turn, and
#                         whether it starts. Nothing is notarized, and no profile is needed.
#   --prerequisites       what only the owner can supply, and the tools, alone: nothing is signed,
#                         and no app is needed. app/scripts/release.sh runs it before it builds.
#   --dry-run             every command a run runs, in order. Nothing runs, and nothing is needed.
#   --out <folder>        the run's folder; build/signing/<short sha>-<UTC time>/ by default.
#
# With no path, the app is app/build/CC for Mac.app, where make-app.sh writes it. The script takes
# names, never a secret: no password, key or token can be given to it, and notarytool reads the
# credential from the Keychain by the profile's name.
#
# The run's folder, which git ignores:
#   signing.log            each command as it ran, its output and its exit status; the home folder
#                          as ~, and the shape of a password, a key or an email address left out
#   walk.md                the entitlement walk, a set a row
#   report.md              what to send back: the result, the walk and each step
#   CC for Mac.app         the signed copy; walk/<set>/ holds each signed copy of the core
#   CC-for-Mac-notary.zip, notary-submission.json, notary-log.json: what went to Apple, and back
#   CC-for-Mac.zip         the stapled app, for the second Mac, written only when every step passed
#
# Exit codes: 0, every step passed (with --walk: the core started under a set; with
# --prerequisites: what the owner supplies, and the tools, are all here); 1, a step failed
# (with --walk: the core started under none), and the report names the fallback to measure next;
# 3, blocked: something only the owner can supply is missing, and the line says what; 64, a usage
# error; 130 or 143, Ctrl-C or SIGTERM. The check on a second Mac is by hand, after the run:
# docs/proofs/signing.md.
#
# The rules it keeps: never --deep, which would sign the core again under the app's identifier;
# never strip or patch the core, whose program is a section of its own (__BUN); inside out,
# herdr-core and cc-hook (CC-52), then the core, then the app, whose signature seals theirs.
# herdr-core is signed under the app's own identifier for it, with no entitlements: none of
# Herdr's; cc-hook, a bun executable as the core is, with the core's set. It is written for
# macOS's own bash 3.2.
set -uo pipefail

ROOT="$(cd "$(dirname "$0")/../.." && pwd -P)"
ENTITLEMENTS="$ROOT/app/entitlements"
CORE_ID=com.commitcycle.mac.core
# The executables beside the core (CC-52), each signed before it under an identifier of its own.
HERDR_ID=com.commitcycle.mac.herdr-core
HOOK_ID=com.commitcycle.mac.hook
DEFAULT_PROFILE=CC-for-Mac
# The requests the timed run sends: enough for JavaScriptCore to compile the hot paths, and for a
# core without its JIT to show in the time (on Linux, 0.3 s with the JIT and 0.8 s without).
ANSWERS=50000
EXIT_BLOCKED=3
EXIT_USAGE=64

# The walk, in order. none and allow-jit are always tried; each set after them only while no set
# before it has started the core. A set named risk-… holds an entitlement that stays out unless
# the core cannot start without it. app/entitlements/README.md says what each holds.
SETS=(none allow-jit allow-jit-unsigned-memory allow-jit-no-page-protection
  risk-library-validation risk-dyld-environment risk-bun-docs)

FALLBACKS=(
  "bun's AOT build without a JIT: the core built with --bytecode, run with JavaScriptCore's JIT off (BUN_JSC_useJIT=0, a fixed value in CoreEnvironment), and signed with no entitlements"
  "a Node single executable application: the same core on Node, through the same walk"
  "the board client written in Swift: no second executable, which the rule that the app reaches CC only through its core would have to give way to"
)

usage() {
  cat <<'EOF'
usage: app/scripts/sign-and-notarize.sh [--identity <name>] [--profile <name>]
                                        [--entitlements <set> | --walk] [--out <folder>]
                                        [--prerequisites] [--dry-run] [<path to CC for Mac.app>]
EOF
}
warn() { printf 'sign-and-notarize: %s\n' "$*" >&2; }

# --- Arguments ---

IDENTITY="${CC_SIGN_IDENTITY:-}"
PROFILE="${CC_NOTARY_PROFILE:-$DEFAULT_PROFILE}"
SET="" WALK_ONLY=0 DRY=0 OUT="" SRC="" CHECK_ONLY=0
while [ $# -gt 0 ]; do
  case "$1" in
    --identity | --profile | --entitlements | --out)
      if [ $# -lt 2 ] || [ -z "$2" ]; then
        warn "$1 needs a value"
        usage >&2
        exit "$EXIT_USAGE"
      fi
      case "$1" in
        --identity) IDENTITY="$2" ;;
        --profile) PROFILE="$2" ;;
        --entitlements) SET="$2" ;;
        --out) OUT="$2" ;;
      esac
      shift
      ;;
    --walk) WALK_ONLY=1 ;;
    --prerequisites) CHECK_ONLY=1 ;;
    --dry-run) DRY=1 ;;
    -h | --help)
      usage
      exit 0
      ;;
    -*)
      warn "no such option: $1"
      usage >&2
      exit "$EXIT_USAGE"
      ;;
    *)
      if [ -n "$SRC" ]; then
        warn "one app at a time: $SRC, then $1"
        exit "$EXIT_USAGE"
      fi
      SRC="$1"
      ;;
  esac
  shift
done

# The shape of an app-specific password: four groups of four lowercase letters, and no more, which
# a path such as app/entitlements/core-risk-dyld-environment.plist also holds unbounded.
PASSWORD_SHAPE='[a-z]{4}-[a-z]{4}-[a-z]{4}-[a-z]{4}'
BOUND_BEFORE='(^|[^A-Za-z0-9-])' BOUND_AFTER='($|[^A-Za-z0-9-])'
for value in "$IDENTITY" "$PROFILE"; do
  if printf '%s' "$value" | grep -Eq "$BOUND_BEFORE$PASSWORD_SHAPE$BOUND_AFTER"; then
    warn "an identity or a profile name has the shape of an app-specific password: give names, never a secret (the value is not shown)"
    exit "$EXIT_USAGE"
  fi
done
if [ "$WALK_ONLY" = 1 ] && [ -n "$SET" ]; then
  warn "--walk tries every set, and --entitlements names one: give one of them"
  exit "$EXIT_USAGE"
fi

# set_file <set>: the set's property list, or nothing for none.
set_file() {
  [ "$1" = none ] || printf '%s' "$ENTITLEMENTS/core-$1.plist"
}
if [ -n "$SET" ] && [ "$SET" != none ] && [ ! -f "$(set_file "$SET")" ]; then
  warn "no entitlement set named $SET: none, or one of $(cd "$ENTITLEMENTS" && for f in core-*.plist; do f="${f#core-}" && printf '%s ' "${f%.plist}"; done)"
  exit "$EXIT_USAGE"
fi

SRC="${SRC:-$ROOT/app/build/CC for Mac.app}"
SRC="${SRC%/}"
# --prerequisites signs nothing, and so needs no app.
if [ "$DRY" = 0 ] && [ "$CHECK_ONLY" = 0 ]; then
  if [ ! -d "$SRC" ] || [ ! -x "$SRC/Contents/MacOS/cc-core" ] || [ ! -x "$SRC/Contents/MacOS/CCForMac" ] ||
    [ ! -x "$SRC/Contents/MacOS/cc-hook" ] || [ ! -x "$SRC/Contents/MacOS/herdr-core" ]; then
    warn "no app at $SRC that holds Contents/MacOS/CCForMac, cc-core, cc-hook and herdr-core: build it first, with"
    warn "  (cd core && bun install --frozen-lockfile && bun run build:darwin-arm64)"
    warn "  bun tools/herdr-core/fetch.ts"
    warn "  app/scripts/make-app.sh core/dist/cc-core-darwin-arm64"
    exit "$EXIT_USAGE"
  fi
  SRC="$(cd "$(dirname "$SRC")" && pwd -P)/$(basename "$SRC")"
fi
SRC_CORE="$SRC/Contents/MacOS/cc-core"

COMMIT="$(git -C "$ROOT" rev-parse HEAD 2>/dev/null || echo "not a git checkout")"
SHORT="$(git -C "$ROOT" rev-parse --short HEAD 2>/dev/null || echo nogit)"
BRANCH="$(git -C "$ROOT" rev-parse --abbrev-ref HEAD 2>/dev/null || echo "no branch")"
DIRTY=""
if [ -n "$(git -C "$ROOT" status --porcelain 2>/dev/null | head -1)" ]; then DIRTY=", with changes not committed"; fi

if [ "$DRY" = 1 ]; then
  OUT="<run folder>"
else
  OUT="${OUT:-$ROOT/build/signing/$SHORT-$(date -u +%Y%m%dT%H%M%SZ)}"
  mkdir -p "$OUT" || exit 1
  OUT="$(cd "$OUT" && pwd -P)"
fi
APP="$OUT/CC for Mac.app"
APP_CORE="$APP/Contents/MacOS/cc-core"
APP_HOOK="$APP/Contents/MacOS/cc-hook"
APP_HERDR="$APP/Contents/MacOS/herdr-core"
# A folder of the run's own for what it reads back, removed at the end only if it holds its mark.
WORK="$(mktemp -d)" || exit 1
if [ -z "$WORK" ] || [ ! -d "$WORK" ]; then
  warn "mktemp made no folder"
  exit 1
fi
: >"$WORK/.sign-and-notarize" || exit 1
LOG=""
[ "$DRY" = 1 ] || LOG="$OUT/signing.log"

remove_work() { if [ -f "$WORK/.sign-and-notarize" ]; then rm -rf "$WORK"; fi; }

# --- What it writes ---

# redact: the shape of a machine key or a poll token, an app-specific password, an email address
# (an Apple ID) and a private key's lines left out. LC_ALL=C: BSD sed in a UTF-8 locale stops at a
# byte that is not UTF-8, and would leave the rest as it was.
redact() {
  LC_ALL=C sed -E \
    -e 's/(ccm|pair)_[A-Za-z0-9_-]{8,}/\1_<left out>/g' \
    -e "s/$BOUND_BEFORE$PASSWORD_SHAPE$BOUND_AFTER/\\1<password left out>\\2/g" \
    -e "s/$BOUND_BEFORE$PASSWORD_SHAPE$BOUND_AFTER/\\1<password left out>\\2/g" \
    -e 's/[A-Za-z0-9._%+-]+@[A-Za-z0-9.-]+\.[A-Za-z]{2,}/<address left out>/g' \
    -e '/PRIVATE KEY/s/.*/<a line naming a private key, left out>/'
}
# tidy: the home folder as ~, then redact. A path quoted from the home folder becomes ~/'…', which
# a shell still reads as the same path.
tidy() {
  local text tilde='~' home="${HOME:-}" quoted_home tilde_quoted
  text="$(
    cat
    printf x
  )"
  text="${text%x}"
  home="${home%/}"
  # bash 3.2, macOS's own, takes a pattern in quotes only as a plain variable: each is one.
  if [ -n "$home" ]; then
    quoted_home="'$home/"
    tilde_quoted="$tilde/'"
    text="${text//"$quoted_home"/$tilde_quoted}"
    text="${text//"$home"/$tilde}"
  fi
  case "$text" in "" | *$'\n') ;; *) text="$text"$'\n' ;; esac
  printf '%s' "$text" | redact
}
# emit <line…>: each line onto the terminal and into the log, tidied.
emit() {
  if [ -n "$LOG" ]; then
    printf '%s\n' "$@" | tidy | tee -a "$LOG"
  else
    printf '%s\n' "$@" | tidy
  fi
}
# emit_file <file> [<lines>]: a file's text, or its last lines, as emit writes.
emit_file() {
  [ -s "$1" ] || return 0
  if [ -n "${2:-}" ]; then tail -n "$2" "$1" | emit_stream; else emit_stream <"$1"; fi
}
emit_stream() {
  if [ -n "$LOG" ]; then tidy | tee -a "$LOG"; else tidy; fi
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

# run <command…>: the command, its output and its exit status, into the log and onto the terminal.
# Its output, as it came, stays in $WORK/out for the caller to read. A dry run only shows it.
run() {
  run_as "$(shown "$@")" "$@"
}
# run_as <what to show> <command…>: as run, showing the line given, for a command written as a
# function or a pipeline.
run_as() {
  local what="$1" status
  shift
  emit "\$ $what"
  [ "$DRY" = 0 ] || return 0
  "$@" >"$WORK/out" 2>&1
  status=$?
  emit_file "$WORK/out"
  emit "→ exit $status"
  return "$status"
}
# out_has <extended regex>: whether the last command's output matches; always, in a dry run.
out_has() { [ "$DRY" = 1 ] || grep -Eq -- "$1" "$WORK/out"; }

# --- Steps, results and the end ---

STEP_TITLES=() STEP_RESULTS=()
CURRENT="" OUTCOME="" FAILED_STEP="" FAILED_WHY="" BLOCKED_WHY=""
# Set once the first signing begins: a failure before it is the build's, and says nothing of signing.
SIGNING_BEGAN=""
STEP_NUMBER=0
step() {
  STEP_NUMBER=$((STEP_NUMBER + 1))
  CURRENT="$STEP_NUMBER. $1"
  emit "" "## $CURRENT"
}
passed() {
  STEP_TITLES+=("$CURRENT")
  STEP_RESULTS+=("passed${1:+: $1}")
}
failed() {
  STEP_TITLES+=("$CURRENT")
  STEP_RESULTS+=("failed: $1")
  FAILED_STEP="$CURRENT" FAILED_WHY="$1"
  emit "failed: $1"
  finish 1
}
blocked() {
  STEP_TITLES+=("$CURRENT")
  STEP_RESULTS+=("blocked: $1")
  BLOCKED_WHY="$1"
  emit "blocked: $1"
  finish "$EXIT_BLOCKED"
}

# bounded <seconds> <stdin> <stdout> <stderr> <command…>: the command, killed if it outlives the
# limit, with status 124. The core reads its requests from a file, as it would from the app's pipe.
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
  # Quietly: bash would print a job notice for a core a signal killed, and the log says it already.
  wait "$BOUNDED_PID" 2>/dev/null
  status=$?
  BOUNDED_PID=""
  return "$status"
}

# The requests: one hello, and $ANSWERS of them.
printf '%s\n' '{"id":1,"method":"hello"}' >"$WORK/hello.in"
seq 1 "$ANSWERS" | awk '{ printf "{\"id\":%d,\"method\":\"hello\"}\n", $1 }' >"$WORK/many.in"

# answers <core> <folder> [VAR=value…]: the core answers hello, then all $ANSWERS requests,
# timed, each under a time limit, started as the app starts it: with only a fixed PATH, HOME and
# TMPDIR (CoreEnvironment), and the variables given. Sets HELLO (yes or no), COUNT, SECS, CODE and
# SAID, the last line it wrote on stderr, or what macOS's crash report says.
answers() {
  local core="$1" dir="$2" status envs
  shift 2
  envs=(PATH=/usr/bin:/bin "HOME=$HOME")
  [ -z "${TMPDIR:-}" ] || envs+=("TMPDIR=$TMPDIR")
  [ $# -eq 0 ] || envs+=("$@")
  HELLO=no COUNT=0 SECS=- CODE=- SAID=""
  emit "\$ printf '%s\n' '{\"id\":1,\"method\":\"hello\"}' | env -i $(shown "${envs[@]}" "$core")"
  if [ "$DRY" = 1 ]; then
    emit "\$ <$ANSWERS hello requests, one a line> | env -i $(shown "${envs[@]}" "$core") | wc -l   # timed"
    return 0
  fi
  mkdir -p "$dir"
  : >"$WORK/mark"
  bounded 30 "$WORK/hello.in" "$dir/hello.out" "$dir/hello.err" env -i "${envs[@]}" "$core"
  status=$?
  CODE="$status"
  head -n 1 "$dir/hello.out" | cut -c1-300 | emit_stream
  emit_file "$dir/hello.err" 10
  [ "$status" != 124 ] || emit "(no answer within 30 s: ended)"
  emit "→ exit $status"
  if [ "$status" = 0 ] && grep -q '"result":{"name":"cc-core"' "$dir/hello.out"; then
    HELLO=yes
    emit "\$ <$ANSWERS hello requests, one a line> | env -i $(shown "${envs[@]}" "$core") | wc -l   # timed"
    TIMEFORMAT=%3R
    {
      time bounded 120 "$WORK/many.in" "$dir/many.out" "$dir/many.err" env -i "${envs[@]}" "$core"
    } 2>"$dir/time"
    status=$?
    CODE="$status"
    COUNT="$(wc -l <"$dir/many.out" | tr -d ' ')"
    SECS="$(tail -n 1 "$dir/time")"
    rm -f "$dir/many.out"
    emit_file "$dir/many.err" 10
    emit "$COUNT of $ANSWERS answers in $SECS s" "→ exit $status"
  fi
  SAID="$(tail -n 1 "$dir/hello.err" 2>/dev/null | cut -c1-160)"
  if [ "$HELLO" = no ] || [ "$CODE" != 0 ]; then crash_report "$dir"; fi
}

# crash_report <folder>: the crash report macOS wrote for the core since answers began, if it
# wrote one, copied into the folder, with its exception and termination lines.
crash_report() {
  local reports="$HOME/Library/Logs/DiagnosticReports" report="" tries=0
  # ReportCrash writes a report a moment after the process dies, and only when a signal killed it.
  [ "$CODE" -gt 128 ] 2>/dev/null || return 0
  while [ "$tries" -lt 50 ]; do
    report="$(find "$reports" -maxdepth 1 -name 'cc-core*.ips' -newer "$WORK/mark" 2>/dev/null | head -1)"
    [ -z "$report" ] || break
    sleep 0.2
    tries=$((tries + 1))
  done
  if [ -z "$report" ]; then
    emit "(no crash report for cc-core in ~/Library/Logs/DiagnosticReports within 10 s)"
    return 0
  fi
  cp "$report" "$1/"
  emit "macOS's crash report, $(basename "$report"), copied into the run's folder:"
  grep -E '"(exception|termination)"' "$report" | head -n 6 | cut -c1-300 | emit_stream
  SAID="$(grep -E -m1 '"exception"' "$report" | sed -e 's/^ *//' -e 's/, *$//' | cut -c1-160)${SAID:+; $SAID}"
}

# jit_by_time <seconds>: which reference the time is nearer, on a log scale; a guess, not a proof.
jit_by_time() {
  awk -v t="$1" -v on="${REF_ON:-}" -v off="${REF_OFF:-}" 'BEGIN {
    if (t !~ /^[0-9.]+$/ || on !~ /^[0-9.]+$/ || off !~ /^[0-9.]+$/ || on <= 0 || off <= 0) { print "-"; exit }
    if (off < on * 1.3) { print "references too close to tell"; exit }
    if (t * t <= on * off) print "nearer JIT on"; else print "nearer JIT off"
  }'
}

# keys_of <set>: the set's entitlements, without com.apple.security.cs.
keys_of() {
  local file
  file="$(set_file "$1")"
  if [ -z "$file" ]; then
    echo none
  else
    sed -n 's|.*<key>com\.apple\.security\.cs\.\([^<]*\)</key>.*|\1|p' "$file" | xargs | sed 's/ /, /g'
  fi
}

# --- Signing ---

SIGN_AS="" IDENTITY_NAME=""
# sign_core <set> <core> [<identifier>]: the core signed first: with its own identifier, a secure
# timestamp, the hardened runtime and the set's entitlements, or none. cc-hook, a bun executable
# too, is signed the same way under its own identifier.
sign_core() {
  local file
  local -a ent
  ent=()
  file="$(set_file "$1")"
  if [ -n "$file" ]; then
    run plutil -lint "$file" || return 1
    ent=(--entitlements "$file")
  fi
  run codesign --force --sign "$SIGN_AS" --identifier "${3:-$CORE_ID}" --timestamp -o runtime ${ent[@]+"${ent[@]}"} "$2"
}
# signed_as_asked <path> <identifier>: the last codesign --display shows the hardened runtime, the
# identifier, a Developer ID and a secure timestamp.
signed_as_asked() {
  out_has '^CodeDirectory .*flags=0x[0-9a-f]*\([^)]*runtime' &&
    out_has "^Identifier=$2\$" &&
    out_has '^Authority=Developer ID Application: ' &&
    out_has '^Timestamp='
}
# entitlements_as_asked <set>: the last codesign --display --entitlements - shows the set's keys,
# and no other: none for none.
entitlements_as_asked() {
  local file want have
  [ "$DRY" = 0 ] || return 0
  file="$(set_file "$1")"
  want=""
  [ -z "$file" ] || want="$(grep -o 'com\.apple\.security\.[A-Za-z0-9.-]*' "$file" | sort -u | xargs)"
  have="$(grep -o 'com\.apple\.security\.[A-Za-z0-9.-]*' "$WORK/out" | sort -u | xargs)"
  [ "$want" = "$have" ]
}

# --- The walk ---

W_SET=() W_KEYS=() W_SIGNED=() W_HELLO=() W_COUNT=() W_SECS=() W_CODE=() W_JIT=() W_SAID=()
CHOSEN="" REF_ON="" REF_OFF=""
row() {
  W_SET+=("$1") W_KEYS+=("$2") W_SIGNED+=("$3") W_HELLO+=("$4") W_COUNT+=("$5") W_SECS+=("$6")
  W_CODE+=("$7") W_JIT+=("$8") W_SAID+=("$9")
}

# walk_set <index>: a copy of the core signed with the set, and whether it starts. Each set signs a
# fresh copy that has never run: no signature changes under a file macOS has already started.
walk_set() {
  local name="${SETS[$1]}" dir core keys
  dir="$OUT/walk/$name"
  core="$dir/cc-core"
  keys="$(keys_of "$name")"
  emit "" "### Set $(($1 + 1)) of ${#SETS[@]}: $name ($keys)"
  if [ "$1" -ge 2 ] && [ -n "$CHOSEN" ]; then
    emit "Not tried: the core already started under $CHOSEN."
    row "$name" "$keys" - - - - - - "not tried: it started under $CHOSEN"
    return 0
  fi
  if [ "$DRY" = 1 ] && [ "$1" -ge 2 ]; then
    emit "Tried only if no set before it started the core."
  fi
  [ "$DRY" = 1 ] || mkdir -p "$dir"
  run cp "$SRC_CORE" "$core" || failed "the core could not be copied into the run's folder"
  if ! sign_core "$name" "$core"; then
    row "$name" "$keys" no - - - - - "codesign refused it: signing.log says why"
    return 0
  fi
  run codesign --display --entitlements - --verbose=2 "$core"
  if ! signed_as_asked "$core" "$CORE_ID" || ! entitlements_as_asked "$name"; then
    row "$name" "$keys" "not as asked" - - - - - "codesign --display shows another identifier or entitlements, or lacks the runtime flag, the Developer ID or the timestamp"
    return 0
  fi
  run codesign --verify --strict --verbose=2 "$core"
  answers "$core" "$dir"
  [ "$DRY" = 0 ] || return 0
  if [ "$HELLO" = yes ] && [ "$CODE" = 0 ] && [ "$COUNT" = "$ANSWERS" ]; then
    [ -n "$CHOSEN" ] || CHOSEN="$name"
    emit "The core started under $name."
  else
    emit "The core did not start under $name, or did not answer every request."
  fi
  row "$name" "$keys" yes "$HELLO" "$COUNT" "$SECS" "$CODE" "$(jit_by_time "$SECS")" "$SAID"
}

walk() {
  local i
  SIGNING_BEGAN=1
  step "The entitlement walk: a copy of the core signed with each set, until one starts it"
  emit "none and allow-jit are always tried; each set after them only while no set before it has started the core."
  for ((i = 0; i < ${#SETS[@]}; i++)); do walk_set "$i"; done
  write_walk
  [ "$DRY" = 0 ] || return 0
  if [ -z "$CHOSEN" ]; then
    case " ${W_SIGNED[*]} " in
      *" yes "*) failed "the core started under no set of the walk" ;;
      *) failed "codesign signed no copy of the core as asked: signing.log says why (the timestamp service, or the terminal's access to the key)" ;;
    esac
  fi
  case "$CHOSEN" in
    risk-*) passed "the core starts under $CHOSEN, and under no narrower set: a risk, which docs/proofs/signing.md writes down" ;;
    *) passed "the core starts under $CHOSEN" ;;
  esac
  emit "The first set the core started under: $CHOSEN ($(keys_of "$CHOSEN"))."
}

cell() {
  local text="$1"
  text="${text//|/\\|}"
  printf '%s' "${text:--}"
}
write_walk() {
  local i
  [ "$DRY" = 0 ] || return 0
  {
    echo "# The entitlement walk"
    echo
    echo "The core, copied from the app make-app.sh built, signed with the Developer ID, a secure timestamp"
    echo "and the hardened runtime under each set in turn, then started as the app starts it: a hello, and"
    echo "$ANSWERS requests, timed. none and allow-jit are always tried; each set after them only while no"
    echo "set before it had started the core. A set named risk-… holds an entitlement that stays out unless"
    echo "the core cannot start without it."
    echo
    echo "The references, the core as built (signed ad hoc, no hardened runtime): $(cell "$REF_ON") s with the"
    echo "JIT, $(cell "$REF_OFF") s with BUN_JSC_useJIT=0, for $ANSWERS answers. The JIT column says which of the"
    echo "two a set's time is nearer: a guess from the time, not a measurement of the JIT."
    echo
    echo "| # | Set | Entitlements (com.apple.security.cs.…) | Signed | Hello | Answers of $ANSWERS | Seconds | Exit | JIT, by the time | What it said |"
    echo "|---:|---|---|---|---|---:|---:|---:|---|---|"
    for ((i = 0; i < ${#W_SET[@]}; i++)); do
      echo "| $((i + 1)) | \`${W_SET[$i]}\` | $(cell "${W_KEYS[$i]}") | $(cell "${W_SIGNED[$i]}") | $(cell "${W_HELLO[$i]}") | $(cell "${W_COUNT[$i]}") | $(cell "${W_SECS[$i]}") | $(cell "${W_CODE[$i]}") | $(cell "${W_JIT[$i]}") | $(cell "${W_SAID[$i]}") |"
    done
    echo
    if [ -n "$CHOSEN" ]; then
      echo "The first set the core started under: \`$CHOSEN\` ($(keys_of "$CHOSEN"))."
      case "$CHOSEN" in risk-*) echo "It holds an entitlement that stays out unless the core cannot start without it: a risk." ;; esac
    else
      echo "The core started under no set."
    fi
  } | tidy >"$OUT/walk.md"
}

# --- Prerequisites ---

# choose_identity: the Developer ID Application identity, by name or SHA-1, or the only one.
choose_identity() {
  local listing="$WORK/identities" line hash name wanted re matches=0 devids=0 status
  local m_hash="" m_name="" d_hash="" d_name="" seen=" "
  emit "\$ security find-identity -v -p codesigning"
  if [ "$DRY" = 1 ]; then
    SIGN_AS="${IDENTITY:-<SHA-1 of the Developer ID Application identity>}"
    emit "(the listing is not kept, as it names every identity this Mac user holds: only the one chosen)"
    return 0
  fi
  security find-identity -v -p codesigning >"$listing" 2>&1
  status=$?
  emit "(the listing is not kept, as it names every identity this Mac user holds: only the one chosen; exit $status)"
  wanted="$(printf '%s' "$IDENTITY" | tr 'a-f' 'A-F')"
  re='^ *[0-9]+\) +([0-9A-Fa-f]{40}) +"(.*)"'
  while IFS= read -r line; do
    [[ $line =~ $re ]] || continue
    hash="$(printf '%s' "${BASH_REMATCH[1]}" | tr 'a-f' 'A-F')"
    name="${BASH_REMATCH[2]}"
    case "$seen" in *" $hash "*) continue ;; esac
    seen="$seen$hash "
    case "$name" in "Developer ID Application: "*)
      devids=$((devids + 1))
      d_hash="$hash" d_name="$name"
      ;;
    esac
    if [ -n "$IDENTITY" ] && { [ "$name" = "$IDENTITY" ] || [ "$hash" = "$wanted" ]; }; then
      matches=$((matches + 1))
      m_hash="$hash" m_name="$name"
    fi
  done <"$listing"
  if [ -n "$IDENTITY" ]; then
    if [ "$matches" = 0 ]; then
      blocked "no valid signing identity named \"$IDENTITY\" in this Mac user's keychains: install the Developer ID Application certificate with its private key in the login keychain (Xcode › Settings › Accounts › Manage Certificates, or developer.apple.com), then run again"
    elif [ "$matches" -gt 1 ]; then
      warn "$matches identities are named \"$IDENTITY\": give the SHA-1 of the one to sign with (security find-identity -v -p codesigning lists it)"
      finish "$EXIT_USAGE"
    fi
    case "$m_name" in
      "Developer ID Application: "*) ;;
      *) blocked "\"$m_name\" is not a Developer ID Application identity, and only one notarizes for distribution outside the App Store: create one at developer.apple.com, in the login keychain of this Mac user" ;;
    esac
    SIGN_AS="$m_hash" IDENTITY_NAME="$m_name"
  else
    if [ "$devids" = 0 ]; then
      blocked "no Developer ID Application identity (the certificate with its private key) in this Mac user's keychains: it takes an Apple Developer Program membership; create the certificate in Xcode › Settings › Accounts › Manage Certificates, or at developer.apple.com, then run again"
    elif [ "$devids" -gt 1 ]; then
      warn "this Mac user holds $devids Developer ID Application identities: name one with --identity or CC_SIGN_IDENTITY"
      finish "$EXIT_USAGE"
    fi
    SIGN_AS="$d_hash" IDENTITY_NAME="$d_name"
  fi
  emit "The identity: $IDENTITY_NAME (SHA-1 $SIGN_AS)."
}

# check_profile: notarytool can use the keychain profile. Its listing is not kept.
check_profile() {
  local status why
  emit "\$ $(shown xcrun notarytool history --keychain-profile "$PROFILE")"
  if [ "$DRY" = 1 ]; then
    emit "(its listing is not kept, as it names every submission the team made)"
    return 0
  fi
  xcrun notarytool history --keychain-profile "$PROFILE" >"$WORK/history" 2>&1
  status=$?
  emit "(its listing is not kept, as it names every submission the team made; exit $status)"
  if [ "$status" != 0 ]; then
    why="$(grep -m1 -i -E 'error|no keychain|unable|denied|invalid|not found' "$WORK/history" | cut -c1-200)"
    [ -n "$why" ] || why="$(head -n 1 "$WORK/history" | cut -c1-200)"
    blocked "notarytool cannot use the keychain profile \"$PROFILE\" (${why:-it said nothing}): save the credential with xcrun notarytool store-credentials $PROFILE --apple-id <Apple ID> --team-id <team ID>, which asks for an app-specific password, or name the profile with --profile"
  fi
}

prerequisites() {
  local os arch tool
  step "What only the owner can supply, and the tools"
  if [ "$DRY" = 1 ]; then
    emit "\$ uname -s; uname -m   # Darwin and arm64: an Apple silicon Mac"
    emit "\$ command -v codesign ditto spctl security otool plutil file xcrun"
  else
    os="$(uname -s 2>/dev/null)"
    arch="$(uname -m 2>/dev/null)"
    emit "This machine: ${os:-unknown} ${arch:-unknown}"
    if [ "$os" != Darwin ] || [ "$arch" != arm64 ]; then
      blocked "this is not an Apple silicon Mac (${os:-unknown} ${arch:-unknown}): the signing runs on the owner's Mac, Apple silicon with macOS 13 or later, in a terminal that does not run under Rosetta"
    fi
    for tool in codesign ditto spctl security otool plutil file xcrun; do
      command -v "$tool" >/dev/null 2>&1 || blocked "$tool is missing: macOS and Xcode 26 or 27 include it"
    done
  fi
  for tool in notarytool stapler; do
    run xcrun --find "$tool" ||
      blocked "xcrun cannot find $tool: install Xcode 26 or 27, open it once, and select it with sudo xcode-select -s /Applications/Xcode.app"
  done
  choose_identity
  if [ "$WALK_ONLY" = 1 ]; then
    emit "The notarytool profile: not needed, as --walk notarizes nothing."
  else
    check_profile
    emit "The notarytool profile: $PROFILE."
  fi
  emit "The second Mac, or a macOS user that never built the app: checked by hand after the run (docs/proofs/signing.md)."
  passed
}

# --- The run ---

header() {
  local macos xcode notary
  if [ "$DRY" = 1 ]; then
    emit "app/scripts/sign-and-notarize.sh --dry-run: what a run does, in order. Nothing runs."
    emit "" "  ROOT=$ROOT" "  the app: $SRC" "  the run's folder: build/signing/<short sha>-<UTC time>/, or --out"
    emit "  the identity: ${IDENTITY:-the one Developer ID Application identity, by its SHA-1}" "  the profile: $PROFILE"
    if [ "$CHECK_ONLY" = 1 ]; then
      emit "  --prerequisites: what only the owner can supply, and the tools, alone; nothing is signed"
    elif [ "$WALK_ONLY" = 1 ]; then
      emit "  --walk: the walk alone, and nothing is notarized"
    elif [ -n "$SET" ]; then
      emit "  the core's entitlements: $SET, and no walk"
    else
      emit "  the core's entitlements: the first set of the walk the core starts under"
    fi
    return 0
  fi
  macos="$(sw_vers -productVersion 2>/dev/null || echo unknown) ($(sw_vers -buildVersion 2>/dev/null || echo "build unknown"))"
  xcode="$(xcodebuild -version 2>/dev/null | tr '\n' ' ' | sed 's/ *$//')"
  notary="$(xcrun notarytool --version 2>/dev/null | head -n 1)"
  MACOS="$(sw_vers -productVersion 2>/dev/null || echo unknown)"
  XCODE_SHORT="$(xcodebuild -version 2>/dev/null | head -n 1)"
  emit "# Signing and notarizing CC for Mac (CC-3)" ""
  emit "- Commit: $COMMIT on $BRANCH$DIRTY"
  emit "- Started: $STARTED"
  emit "- macOS $macos, $(uname -m 2>/dev/null)"
  emit "- Xcode: ${xcode:-not found}; notarytool ${notary:-not found}"
  emit "- The app: $SRC"
  if [ "$CHECK_ONLY" = 1 ]; then
    emit "- The run: --prerequisites, what only the owner can supply and the tools, alone"
  elif [ "$WALK_ONLY" = 1 ]; then
    emit "- The run: --walk, the walk alone"
  elif [ -n "$SET" ]; then
    emit "- The core's entitlements: $SET, as asked, and no walk"
  else
    emit "- The core's entitlements: the first set of the walk the core starts under"
  fi
}

# The steps after the walk, for the app.
the_app_as_built() {
  step "The app as make-app.sh built it"
  run codesign --verify --strict --verbose=2 "$SRC" ||
    failed "the app as built does not verify: build it again with app/scripts/make-app.sh"
  run codesign --display --verbose=2 "$SRC_CORE"
  run file "$SRC_CORE"
  # Never strip the core: bun keeps the program in a section of its own. Recorded, not judged:
  # the hello below is what fails a core that lost its program.
  run_as "otool -l $(shown "$SRC_CORE") | grep -i -A 3 __bun" bun_section "$SRC_CORE" ||
    emit "(otool found no __BUN section: the hello below says whether the core still holds its program)"
  if [ "$WALK_ONLY" = 0 ]; then
    run ditto "$SRC" "$APP" || failed "the app could not be copied into the run's folder"
  fi
  passed
}
# run_as calls it by its name, which the linter cannot follow.
# shellcheck disable=SC2317,SC2329
bun_section() { otool -l "$1" | grep -i -A 3 __bun; }

the_core_as_built() {
  step "The core as built answers, with the JIT and without it: the references"
  answers "$SRC_CORE" "$OUT/walk/as-built"
  if [ "$DRY" = 0 ]; then
    if [ "$HELLO" != yes ] || [ "$COUNT" != "$ANSWERS" ]; then
      failed "the core as make-app.sh built it does not answer, before any signing: build it again"
    fi
    REF_ON="$SECS"
  fi
  answers "$SRC_CORE" "$OUT/walk/as-built-no-jit" BUN_JSC_useJIT=0
  if [ "$DRY" = 0 ]; then
    if [ "$HELLO" = yes ] && [ "$COUNT" = "$ANSWERS" ]; then REF_OFF="$SECS"; fi
    emit "References: $REF_ON s with the JIT, ${REF_OFF:-no answer} s without it."
  fi
  passed "${REF_ON:+$REF_ON s with the JIT, ${REF_OFF:--} s without}"
}

CDHASH="" SUBMISSION="" NOTARY_STATUS=""
sign_the_app() {
  SIGNING_BEGAN=1
  step "Sign herdr-core and cc-hook, then the core, then the app: inside out, never --deep"
  # herdr-core first, with no entitlements: --force replaces Herdr's signature, and none of its
  # entitlements is kept, as none is passed.
  run codesign --force --sign "$SIGN_AS" --identifier "$HERDR_ID" --timestamp -o runtime "$APP_HERDR" ||
    failed "codesign did not sign herdr-core"
  run codesign --display --entitlements - --verbose=2 "$APP_HERDR"
  signed_as_asked "$APP_HERDR" "$HERDR_ID" ||
    failed "herdr-core's signature lacks the hardened runtime, its identifier, the Developer ID or the timestamp"
  entitlements_as_asked none || failed "herdr-core's signature holds entitlements, and it carries none"
  sign_core "$CORE_SET" "$APP_HOOK" "$HOOK_ID" || failed "codesign did not sign cc-hook"
  run codesign --display --entitlements - --verbose=2 "$APP_HOOK"
  signed_as_asked "$APP_HOOK" "$HOOK_ID" ||
    failed "cc-hook's signature lacks the hardened runtime, its identifier, the Developer ID or the timestamp"
  entitlements_as_asked "$CORE_SET" || failed "cc-hook's signature does not hold exactly the entitlements of $CORE_SET"
  sign_core "$CORE_SET" "$APP_CORE" || failed "codesign did not sign the core"
  run codesign --display --entitlements - --verbose=2 "$APP_CORE"
  signed_as_asked "$APP_CORE" "$CORE_ID" ||
    failed "the core's signature lacks the hardened runtime, its identifier, the Developer ID or the timestamp"
  entitlements_as_asked "$CORE_SET" || failed "the core's signature does not hold exactly the entitlements of $CORE_SET"
  run codesign --force --sign "$SIGN_AS" --timestamp -o runtime "$APP" || failed "codesign did not sign the app"
  passed "herdr-core with none, cc-hook and the core with $CORE_SET, then the app"

  step "Verify the signatures"
  run codesign --verify --strict --verbose=2 "$APP" || failed "the app's signature does not verify"
  run codesign --verify --strict --verbose=2 "$APP_CORE" || failed "the core's signature does not verify"
  run codesign --verify --strict --verbose=2 "$APP_HOOK" || failed "cc-hook's signature does not verify"
  run codesign --verify --strict --verbose=2 "$APP_HERDR" || failed "herdr-core's signature does not verify"
  run codesign --display --verbose=4 "$APP" || failed "codesign cannot show the app's signature"
  signed_as_asked "$APP" com.commitcycle.mac ||
    failed "the app's signature lacks the hardened runtime, its identifier, the Developer ID or the timestamp"
  if [ "$DRY" = 0 ]; then CDHASH="$(sed -n 's/^CDHash=//p' "$WORK/out" | head -n 1)"; fi
  # The app's signature must not have replaced the core's: --deep would have.
  run codesign --display --verbose=2 "$APP_CORE"
  out_has "^Identifier=$CORE_ID\$" || failed "the core no longer carries its own identifier: it was signed again with the app"
  run codesign --display --verbose=2 "$APP_HOOK"
  out_has "^Identifier=$HOOK_ID\$" || failed "cc-hook no longer carries its own identifier: it was signed again with the app"
  run codesign --display --verbose=2 "$APP_HERDR"
  out_has "^Identifier=$HERDR_ID\$" || failed "herdr-core no longer carries its own identifier: it was signed again with the app"
  passed "${CDHASH:+CDHash $CDHASH}"

  step "The signed core answers, before it goes to Apple"
  answers "$APP_CORE" "$OUT/signed-core"
  if [ "$DRY" = 0 ] && { [ "$HELLO" != yes ] || [ "$COUNT" != "$ANSWERS" ]; }; then
    failed "the core signed with $CORE_SET does not answer"
  fi
  passed "${SECS:+$COUNT answers in $SECS s}"
}

notarize() {
  local zip="$OUT/CC-for-Mac-notary.zip"
  step "Notarize"
  run ditto -c -k --keepParent "$APP" "$zip" || failed "ditto could not zip the app"
  run xcrun notarytool submit "$zip" --keychain-profile "$PROFILE" --wait --timeout 2h --output-format json
  if [ "$DRY" = 1 ]; then
    SUBMISSION="<submission id>"
  else
    cp "$WORK/out" "$WORK/submission"
    tidy <"$WORK/submission" >"$OUT/notary-submission.json"
    SUBMISSION="$(sed -n 's/.*"id" *: *"\([^"]*\)".*/\1/p' "$WORK/submission" | head -n 1)"
    NOTARY_STATUS="$(sed -n 's/.*"status" *: *"\([^"]*\)".*/\1/p' "$WORK/submission" | head -n 1)"
    if [ -z "$SUBMISSION" ]; then
      failed "notarytool returned no submission id: signing.log has what it said"
    fi
  fi
  # The log, kept whatever the answer: on a failure it says why, and on an acceptance it may warn.
  run xcrun notarytool log "$SUBMISSION" --keychain-profile "$PROFILE" "$OUT/notary-log.json"
  if [ "$DRY" = 0 ] && [ -s "$OUT/notary-log.json" ]; then
    emit "notary-log.json, as Apple wrote it:"
    emit_file "$OUT/notary-log.json"
  fi
  if [ "$DRY" = 0 ] && [ "$NOTARY_STATUS" != Accepted ]; then
    failed "Apple did not accept submission $SUBMISSION: its status is ${NOTARY_STATUS:-not known}, and notary-log.json says why"
  fi
  passed "${SUBMISSION:+submission $SUBMISSION, $NOTARY_STATUS}"

  step "Staple the ticket"
  run xcrun stapler staple "$APP" || failed "stapler did not staple the ticket"
  run xcrun stapler validate "$APP" || failed "stapler does not find the ticket in the app"
  passed

  step "Gatekeeper"
  run spctl -a -vvv -t execute "$APP" || failed "spctl rejects the app"
  if ! out_has '(^|: )accepted' || ! out_has 'source=Notarized Developer ID'; then
    failed "spctl does not report the app as accepted from a Notarized Developer ID"
  fi
  run codesign --verify --strict --verbose=2 "$APP" || failed "the stapled app's signature does not verify"
  passed "accepted, source=Notarized Developer ID"

  step "The core inside the stapled app answers hello"
  answers "$APP_CORE" "$OUT/stapled-core"
  if [ "$DRY" = 0 ] && { [ "$HELLO" != yes ] || [ "$COUNT" != "$ANSWERS" ]; }; then
    failed "the core inside the stapled app does not answer"
  fi
  passed "${SECS:+$COUNT answers in $SECS s}"

  step "Zip the stapled app for the second Mac"
  run ditto -c -k --keepParent "$APP" "$OUT/CC-for-Mac.zip" || failed "ditto could not zip the stapled app"
  if [ "$DRY" = 1 ] || command -v shasum >/dev/null 2>&1; then run shasum -a 256 "$OUT/CC-for-Mac.zip"; fi
  passed
}

# --- The end ---

write_report() {
  local i
  {
    echo "# Signing and notarizing CC for Mac (CC-3)"
    echo
    echo "\`$SUMMARY\`"
    echo
    echo "- Commit: $COMMIT on $BRANCH$DIRTY"
    echo "- Started: $STARTED, and took $(($((SECONDS - RUN_START)) / 60)):$(printf '%02d' $(($((SECONDS - RUN_START)) % 60)))"
    echo "- Mac: macOS ${MACOS:-unknown}; ${XCODE_SHORT:-Xcode unknown}"
    echo "- The identity: ${IDENTITY_NAME:-not chosen}${SIGN_AS:+ (SHA-1 $SIGN_AS)}"
    if [ "$WALK_ONLY" = 1 ]; then echo "- The run: --walk, the walk alone"; else echo "- The notarytool profile: $PROFILE"; fi
    echo "- The core's entitlements: ${CORE_SET:-none chosen}${CORE_SET:+ ($(keys_of "$CORE_SET"))}"
    [ -z "$SUBMISSION" ] || echo "- The submission: $SUBMISSION, ${NOTARY_STATUS:-status not known}"
    [ -z "$CDHASH" ] || echo "- The app's CDHash: $CDHASH (the second Mac's must be the same)"
    echo
    echo "| Step | Result |"
    echo "|---|---|"
    for ((i = 0; i < ${#STEP_TITLES[@]}; i++)); do
      echo "| $(cell "${STEP_TITLES[$i]}") | $(cell "${STEP_RESULTS[$i]}") |"
    done
    if [ -f "$OUT/walk.md" ]; then
      echo
      sed -e '1s/^# /## /' "$OUT/walk.md"
    fi
    echo
    echo "## Next"
    echo
    next_steps
    if [ -n "$FAILED_STEP" ]; then
      echo
      echo "## The end of signing.log"
      echo
      echo '````text'
      tail -n 40 "$LOG"
      echo '````'
    fi
  } | tidy >"$OUT/report.md"
}

next_steps() {
  local i
  case "$OUTCOME" in
    passed)
      if [ "$CHECK_ONLY" = 1 ]; then
        echo "What only the owner can supply, and the tools, are all here. Nothing was signed."
      elif [ "$WALK_ONLY" = 1 ]; then
        echo "The core starts under $CHOSEN. Run again without --walk to sign the app with it, notarize and staple."
      else
        echo "Take CC-for-Mac.zip to a Mac, or a macOS user, that never built the app, through a browser,"
        echo "and check it by hand as docs/proofs/signing.md says: only the standard prompt for an app"
        echo "from the internet, spctl -a -vvv -t execute reports source=Notarized Developer ID, the CDHash"
        echo "above, and the core inside answers hello."
      fi
      ;;
    blocked)
      echo "The task is blocked, not failed: $BLOCKED_WHY."
      echo "docs/proofs/signing.md lists what the owner supplies before a run."
      ;;
    usage) echo "A usage error, which the terminal names: nothing was signed." ;;
    interrupted) echo "$FAILED_WHY at $FAILED_STEP: run it again." ;;
    *)
      echo "It failed at $FAILED_STEP: $FAILED_WHY."
      if [ -z "$SIGNING_BEGAN" ]; then
        echo "It failed before anything was signed: fix the build and run again. This says nothing yet of signing."
        return 0
      fi
      echo "The fallbacks to measure next, in order (docs/proofs/signing.md says which failure points to which):"
      for ((i = 0; i < ${#FALLBACKS[@]}; i++)); do echo "$((i + 1)). ${FALLBACKS[$i]}"; done
      ;;
  esac
}

FINISHED=""
finish() {
  local code="$1" what
  [ -z "$FINISHED" ] || exit "$code"
  FINISHED=1
  if [ "$DRY" = 1 ]; then
    emit "" "A run ends by writing walk.md and report.md in its folder, and printing the line to send back."
    remove_work
    exit "$code"
  fi
  case "$code" in
    0) OUTCOME=passed ;;
    "$EXIT_BLOCKED") OUTCOME=blocked ;;
    "$EXIT_USAGE") OUTCOME=usage ;;
    130 | 143) OUTCOME=interrupted ;;
    *) OUTCOME=failed ;;
  esac
  case "$OUTCOME" in
    passed)
      if [ "$CHECK_ONLY" = 1 ]; then
        what="the prerequisites are here, and nothing was signed"
      elif [ "$WALK_ONLY" = 1 ]; then
        what="the core starts under $CHOSEN"
        case "$CHOSEN" in risk-*) what="$what, a risk" ;; esac
      else
        what="core: $CORE_SET · notarized, stapled, Notarized Developer ID, hello answered"
      fi
      ;;
    blocked) what="blocked: $BLOCKED_WHY" ;;
    usage) what="a usage error" ;;
    interrupted) what="$FAILED_WHY at $FAILED_STEP" ;;
    *) what="failed at ${FAILED_STEP:-the run}: ${FAILED_WHY:-$code}" ;;
  esac
  SUMMARY="sign-and-notarize$([ "$CHECK_ONLY" = 0 ] || printf ' --prerequisites')$([ "$WALK_ONLY" = 0 ] || printf ' --walk') $SHORT · macOS ${MACOS:-unknown} · ${XCODE_SHORT:-no Xcode} · $what · exit $code"
  SUMMARY="$(printf '%s' "$SUMMARY" | tidy)"
  write_walk_if_any
  write_report
  emit "" "## Next"
  next_steps | emit_stream
  emit "" "The run's folder: $OUT" "Send back $OUT/report.md, and this line:" "$SUMMARY"
  remove_work
  exit "$code"
}
write_walk_if_any() { [ "${#W_SET[@]}" -eq 0 ] || write_walk; }

# The traps call it, which the linter cannot follow.
# shellcheck disable=SC2317,SC2329
on_signal() {
  [ -z "$BOUNDED_PID" ] || kill -KILL "$BOUNDED_PID" 2>/dev/null
  FAILED_STEP="${CURRENT:-the run}" FAILED_WHY="SIG$1 ended it"
  if [ "$1" = INT ]; then finish 130; else finish 143; fi
}
trap 'on_signal INT' INT
trap 'on_signal TERM' TERM
trap remove_work EXIT

STARTED="$(date -u '+%Y-%m-%d %H:%M:%S UTC')"
RUN_START=$SECONDS
MACOS="" XCODE_SHORT="" SUMMARY=""
CORE_SET="$SET"

header
prerequisites
if [ "$CHECK_ONLY" = 1 ]; then finish 0; fi
the_app_as_built
the_core_as_built
if [ -z "$SET" ]; then
  walk
  CORE_SET="${CHOSEN:-<set>}"
  [ "$DRY" = 0 ] || [ "$WALK_ONLY" = 1 ] || emit "" "<set> below: the first set of the walk the core started under."
fi
if [ "$WALK_ONLY" = 1 ]; then finish 0; fi
sign_the_app
notarize
finish 0
