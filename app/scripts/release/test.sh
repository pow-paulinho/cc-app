#!/usr/bin/env bash
# The checks this test gives to eval expand when they run, and its patterns hold the backticks of
# the reports they read.
# shellcheck disable=SC2016
#
# The test of app/scripts/release.sh, on Linux (CC-53). It makes releases in checkouts of their
# own (app/scripts/release/fixture.sh), with CC-3's stand-ins for codesign, notarytool, stapler,
# spctl and the rest of what sign-and-notarize.sh runs, and app/scripts/release/standin.sh for bun,
# swift, plutil, ditto -x, shasum, git and every command that could upload.
#
# It checks that a dry run prints the whole release in order and runs nothing; that each missing
# prerequisite stops the release as blocked, with exit code 3, the prerequisite named and nothing
# built; that a release refuses, with exit code 64 and nothing written, a Mac check report that is
# not a passing --app-steps run at HEAD, and versions that disagree once built; that a failed step
# ends it with exit code 1 and no zip; and that a full release builds the core, makes the app,
# signs the core before the app, both with --timestamp and -o runtime and never --deep, never
# strips the core, uploads nothing but the one submission to Apple's notary service, keeps no
# secret shape in what it writes or prints, and leaves the zip, its SHA-256 and report.md in
# build/release/<version>/. Then the checks bite: each runs against a planted copy that breaks its
# rule, and must catch it.
#
# Then --publish (CC-59), with stand-ins for gh and git that reach nothing: the GitHub release is a
# file the stand-in gh writes, and the tap a bare repository of the fixture's own, which git reaches
# as https://github.com/example-owner/homebrew-tap.git. It checks that a dry run lists every command
# of a publish, in order, and runs none; that each refusal (an argument missing or out of place, gh
# not signed in, a release that exists, a tap checkout that is dirty, and the rest) exits 64 with its
# words, before anything is published and with nothing written beside the release; that gh missing
# is blocked, exit 3; that a publish of the release the full release made, and of the recorded one
# in tools/release/fixtures/release/, makes the release with the zip and its SHA-256 and pushes
# exactly the cask tools/release/cask.ts writes; and that a push or a release that fails says what
# was published and how to finish.
#
#   app/scripts/release/test.sh
#
# RELEASE_TEST_BASH names the bash every script of the release runs in, bash on PATH by default:
# macOS runs them in its own bash 3.2, and RELEASE_TEST_BASH=<a bash 3.2> checks them there. The
# test and the stand-ins keep the bash they run in.
#
# RELEASE_TEST_PLANT=<kind> makes the full release run on a planted copy that breaks one rule, and
# the test must then fail: a way to see that it does. The kinds: deep, app-first, no-timestamp,
# no-runtime, strip, upload, secret and env; for herdr-core and cc-hook (CC-52), herdr-entitled,
# herdr-no-runtime, herdr-after-app, herdr-strip, hook-bare, hook-no-timestamp, hook-identifier and
# hook-strip; and the copies of sign-and-notarize.sh whose zip breaks a rule after its own checks
# passed, zip-herdr-unhardened, zip-herdr-entitled, zip-herdr-changed, zip-herdr-replaced,
# zip-hook-bare, zip-hook-stripped, zip-hook-replaced and zip-hook-after-app.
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
mark=".release-test"
: >"$work/$mark" || exit 1
out="$work/out"
python="$(command -v python3 || true)"
# How many steps tools/mac-check.sh runs: a passing Mac check holds a row for each.
steps="$(bash "$repo/tools/mac-check.sh" --list | grep -c .)"
script_bash="$(command -v "${RELEASE_TEST_BASH:-bash}" || true)"
if [ -z "$script_bash" ]; then
  echo "not ok - no bash at ${RELEASE_TEST_BASH:-bash}"
  exit 1
fi
if [ -z "$python" ]; then
  echo "not ok - python3 is needed, for the stand-in plutil"
  exit 1
fi
if [ ! -x "$(command -v bun || echo "${HOME:-}/.bun/bin/bun")" ]; then
  echo "not ok - bun is needed, for tools/release/cask.ts, which a publish runs"
  exit 1
fi
PLANT="${RELEASE_TEST_PLANT:-}"
case "$PLANT" in
  "" | deep | app-first | no-timestamp | no-runtime | strip | upload | secret | env) ;;
  herdr-entitled | herdr-no-runtime | herdr-after-app | herdr-strip) ;;
  hook-bare | hook-no-timestamp | hook-identifier | hook-strip) ;;
  zip-herdr-unhardened | zip-herdr-entitled | zip-herdr-changed | zip-herdr-replaced) ;;
  zip-hook-bare | zip-hook-stripped | zip-hook-replaced | zip-hook-after-app) ;;
  *)
    echo "not ok - no such plant: $PLANT"
    exit 1
    ;;
esac
# The version the scripts will see, from that bash itself.
echo "# The release runs in bash $("$script_bash" -c 'echo "$BASH_VERSION"')"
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

# --- A checkout to release from ---

# The secrets a release must never write or print: in its environment, in what the stand-in tools
# print on their way, and in the Mac check's report.
ENV_SECRETS=(CC_NOTARY_PASSWORD=wxyz-wxyz-wxyz-wxyz APPLE_ID=owner@example.com CC_SIGNING_TOKEN=Q7x9Lm2Np4Rs8Vw1Shapeless)
SECRETS=(wxyz-wxyz-wxyz-wxyz owner@example.com Q7x9Lm2Np4Rs8Vw1Shapeless abcd-efgh-ijkl-mnop
  ccm_live_9f8e7d6c5b4a3210zz s3cr3tPassw0rd "BEGIN PRIVATE KEY" pair_7Hk2Lm9Np4Qr8St1
  gho_9Zq8Yx7Wv6Ut5Sr4Qp3On2Ml1Kk0Jj)

case_number=0
fresh() {
  [ -f "$work/$mark" ] || exit 1
  case_number=$((case_number + 1))
  fixture="$work/case-$case_number"
  "$here/fixture.sh" "$fixture" "$script_bash" || exit 1
  tree="$fixture/home/cc-app" home="$fixture/home" bin="$fixture/bin" state="$fixture/state"
  rel="$tree/build/release/0.1.0"
  # What the stand-in gh writes for the GitHub release v0.1.0 a publish makes (CC-59).
  the_release="$state/gh/releases/example-owner%cc-for-mac-releases/v0.1.0"
}
# release <VAR=value…> [-- arguments]: release.sh in the checkout, in an environment of its own,
# its output in $out and its status in $status.
release() {
  local vars=()
  while [ $# -gt 0 ] && [ "$1" != -- ]; do
    vars+=("$1")
    shift
  done
  [ $# -eq 0 ] || shift
  (cd "$tree" && env -i PATH="$bin:/usr/bin:/bin" HOME="$home" STANDIN_STATE="$state" STANDIN_PYTHON="$python" \
    ${vars[@]+"${vars[@]}"} "$script_bash" app/scripts/release.sh "$@") >"$out" 2>&1
  status=$?
}
fixture_git() { GIT_CONFIG_NOSYSTEM=1 GIT_CONFIG_GLOBAL=/dev/null HOME="$home" git -C "$tree" -c user.name=test -c user.email=test@example.com "$@"; }
# commit_and_push <subject>: what changed in the checkout, on main as origin holds it.
commit_and_push() {
  fixture_git add -A && fixture_git commit -q -m "$1" && fixture_git push -q origin main 2>/dev/null
}
# replace <file> <old> <new>: in the checkout's copy, the old text once, or the test fails.
replace() {
  "$python" -I -c '
import sys
path, old, new = sys.argv[1], sys.argv[2], sys.argv[3]
text = open(path).read()
if text.count(old) != 1:
    sys.exit("the text to replace is in %s %d times" % (path, text.count(old)))
open(path, "w").write(text.replace(old, new))
' "$tree/$1" "$2" "$3"
}
# mac_check <fixture> [another]: a recorded report of tools/mac-check.sh, at the checkout's HEAD
# unless another is given, with a secret-shaped line planted; its path in $report.
mac_check() {
  local recorded commit head
  report="$fixture/$1.md"
  recorded="$repo/tools/release/fixtures/mac-check/$1.md"
  commit="$(sed -n 's/^- Commit: \([0-9a-f]\{40\}\) on .*/\1/p' "$recorded")"
  head="$(fixture_git rev-parse HEAD)"
  if [ "${2:-}" = another ]; then head="$commit"; fi
  sed -e "s/$commit/$head/g" -e "s/$(printf '%s' "$commit" | cut -c1-7)/$(printf '%s' "$head" | cut -c1-7)/g" "$recorded" >"$report"
  echo "- A stray line: pair_7Hk2Lm9Np4Qr8St1" >>"$report"
}
show_on_failure() {
  if [ "$failures" -gt "$1" ]; then
    echo "--- the release printed:"
    cat "$out"
    echo "--- the calls:"
    cat "$state/calls.log"
  fi
}

# The rules, read from the calls the stand-ins wrote down, or from any file of calls. With pipefail,
# a reader at the end of a pipe never stops early, as grep -q does: the writer before it would die of
# SIGPIPE, and the pipe would answer 141, the opposite of what was found.
calls() { cat "${CALLS:-$state/calls.log}"; }
found() { grep "$@" >/dev/null; }
signings() { calls | grep -E '^codesign .* --sign '; }
called() { calls | found -E -- "$1"; }
not_called() { ! called "$1"; }
line_of() { calls | grep -nE -m1 -- "$1" | cut -d: -f1; }
# Inside out: for each app signed, herdr-core, cc-hook and the core inside it were each signed
# before the app's first signing, and nothing inside the app is signed after the app's last.
core_before_app() {
  signings | awk '
    { n++; p = $0; sub(/.* \//, "/", p); sig[n] = p }
    END {
      bad = 0; apps = 0
      for (i = 1; i <= n; i++) {
        p = sig[i]
        if (p !~ /CC for Mac\.app$/ || (p in seen)) continue
        seen[p] = 1; apps++; first = 0; last = 0; core = 0; hook = 0; herdr = 0
        for (j = 1; j <= n; j++) {
          if (sig[j] == p) { if (!first) first = j; last = j }
          if (sig[j] == p "/Contents/MacOS/cc-core") core = j
          if (sig[j] == p "/Contents/MacOS/cc-hook") hook = j
          if (sig[j] == p "/Contents/MacOS/herdr-core") herdr = j
        }
        if (!core || core > first || !hook || hook > first || !herdr || herdr > first) bad = 1
        for (j = last + 1; j <= n; j++) if (index(sig[j], p "/") == 1) bad = 1
      }
      exit (bad || !apps)
    }'
}
never_deep() { ! calls | grep -E '^codesign ' | found -E -- '(^| )--deep( |$)'; }
# Every signing with the Developer ID, the ad hoc ones make-app.sh makes aside.
every_signing_hardened() {
  local line seen=0
  while IFS= read -r line; do
    case "$line" in *" --sign - "*) continue ;; esac
    seen=1
    case "$line" in *" --timestamp "*) ;; *) return 1 ;; esac
    case "$line" in *" -o runtime "*) ;; *) return 1 ;; esac
  done < <(signings)
  [ "$seen" = 1 ]
}
# signed_as <file name> <identifier>: every signing of that file inside an app gives it that identifier.
signed_as() {
  local line seen=0
  while IFS= read -r line; do
    seen=1
    case "$line" in *" --identifier $2 "*) ;; *) return 1 ;; esac
  done < <(signings | grep -E "/Contents/MacOS/$1\$")
  [ "$seen" = 1 ]
}
cores_have_own_identifier() {
  signed_as cc-core com.commitcycle.mac.core && signed_as cc-hook com.commitcycle.mac.hook &&
    signed_as herdr-core com.commitcycle.mac.herdr-core
}
# herdr-core is signed with no entitlements: none of Herdr's, and none of ours.
herdr_core_bare() {
  ! signings | grep -E '/Contents/MacOS/herdr-core$' | found -E -- '(^| )--entitlements '
}
# cc-hook is signed with the core's set, as the core is, whenever the Developer ID signs it.
hook_has_core_set() {
  local line seen=0
  while IFS= read -r line; do
    case "$line" in *" --sign - "*) continue ;; esac
    seen=1
    case "$line" in *" --entitlements "*"/app/entitlements/core-allow-jit.plist "*) ;; *) return 1 ;; esac
  done < <(signings | grep -E '/Contents/MacOS/cc-hook$')
  [ "$seen" = 1 ]
}
# Nothing rewrites the core, cc-hook or herdr-core: no strip, lipo or patch, and each in the signed
# app is the one bun built or fetch.ts fetched, byte for byte.
sum_of() { "$python" -I -c 'import hashlib, sys; print(hashlib.sha256(open(sys.argv[1], "rb").read()).hexdigest())' "$1"; }
never_strips() {
  local macos="$rel/signing/CC for Mac.app/Contents/MacOS"
  not_called '^(strip|lipo|install_name_tool|codesign_allocate|bitcode_strip) ' &&
    [ -f "$macos/cc-core" ] && [ "$(sum_of "$macos/cc-core")" = "$(cat "$state/core-built.sha256")" ] &&
    [ -f "$macos/cc-hook" ] && [ "$(sum_of "$macos/cc-hook")" = "$(cat "$state/hook-built.sha256")" ] &&
    [ -f "$macos/herdr-core" ] && [ "$(sum_of "$macos/herdr-core")" = "$(sum_of "$state/herdr-release/herdr-core")" ]
}
# Nothing leaves the Mac but the one submission to Apple's notary service.
nothing_uploaded() {
  not_called '^(curl|wget|scp|sftp|rsync|ssh|ftp|nc|gh|aws|gsutil|rclone|az|s3cmd)( |$)' &&
    not_called '^git( -[Cc] [^ ]+)* push( |$)' && [ "$(calls | grep -cE '^xcrun notarytool submit ')" -le 1 ]
}
names_only() {
  calls | grep -E '^xcrun notarytool (submit|log|history|info|wait)' | found -v -e '--keychain-profile' && return 1
  ! calls | grep -E '^xcrun notarytool' | found -E -- '--password|--apple-id|--team-id|--key |--key-id|--issuer|(^| )-p '
}
# No planted secret reaches what the release writes or prints.
no_secrets() {
  local file secret
  for file in "$out" "$rel/report.md" "$rel/release.log" "$rel/mac-check.md" "$rel/signing/report.md" "$rel/signing/signing.log" \
    "$rel/publish.md" "$rel/publish.log" "$rel/Casks/cc-for-mac.rb"; do
    [ -f "$file" ] || continue
    for secret in "${SECRETS[@]}"; do
      if grep -qF -- "$secret" "$file"; then
        echo "# $secret is in ${file#"$work"/}"
        return 1
      fi
    done
  done
}
# The core and cc-hook start with the app's environment, and nothing of the release's: HOME, PATH
# and TMPDIR, and BUN_JSC_useJIT=0 for sign-and-notarize.sh's reference without the JIT.
core_env_bare() {
  [ -s "$state/core-env.log" ] &&
    ! grep -vxE '(BUN_JSC_useJIT|HOME|PATH|TMPDIR)( (BUN_JSC_useJIT|HOME|PATH|TMPDIR))*' "$state/core-env.log" | found .
}
nothing_built() { not_called '^bun run build' && not_called '^swift build' && [ -z "$(signings)" ]; }
# The bare repository that stands for the tap on github.com, and where a publish puts a release (CC-59).
tap_git() { GIT_CONFIG_NOSYSTEM=1 GIT_CONFIG_GLOBAL=/dev/null git --git-dir="$state/github/example-owner/homebrew-tap.git" "$@"; }
REPOS=(--releases-repo example-owner/cc-for-mac-releases --tap example-owner/tap)
nothing_written() { [ ! -e "$tree/build/release" ]; }
no_zip() { [ ! -e "$rel/CC-for-Mac-0.1.0.zip" ]; }
says() { grep -qF -- "$1" "$out"; }
last_line_is() { tail -n 1 "$out" | found -E -- "$1"; }

# plant <kind>: the checkout's copy of the release breaks one rule, committed and pushed as main, so
# the release goes ahead with it.
plant() {
  case "$1" in
    deep)
      replace app/scripts/sign-and-notarize.sh 'run codesign --force --sign "$SIGN_AS" --timestamp -o runtime "$APP" ||' \
        'run codesign --force --deep --sign "$SIGN_AS" --timestamp -o runtime "$APP" ||'
      ;;
    app-first)
      replace app/scripts/sign-and-notarize.sh '  run codesign --force --sign "$SIGN_AS" --timestamp -o runtime "$APP" || failed "codesign did not sign the app"
' '' &&
        replace app/scripts/sign-and-notarize.sh '  sign_core "$CORE_SET" "$APP_CORE" || failed "codesign did not sign the core"
' '  run codesign --force --sign "$SIGN_AS" --timestamp -o runtime "$APP" || failed "codesign did not sign the app"
  sign_core "$CORE_SET" "$APP_CORE" || failed "codesign did not sign the core"
'
      ;;
    no-timestamp)
      replace app/scripts/sign-and-notarize.sh 'run codesign --force --sign "$SIGN_AS" --timestamp -o runtime "$APP" ||' \
        'run codesign --force --sign "$SIGN_AS" -o runtime "$APP" ||'
      ;;
    no-runtime)
      replace app/scripts/sign-and-notarize.sh '--identifier "${3:-$CORE_ID}" --timestamp -o runtime ${ent' '--identifier "${3:-$CORE_ID}" --timestamp ${ent'
      ;;
    strip)
      replace app/scripts/release.sh '  run_in core bun run build:darwin-arm64 || failed "bun did not build the core and cc-hook for darwin-arm64"
' '  run_in core bun run build:darwin-arm64 || failed "bun did not build the core and cc-hook for darwin-arm64"
  run strip "$CORE"
'
      ;;
    # cc-hook and herdr-core (CC-52), each against one rule of the test's own.
    herdr-entitled)
      replace app/scripts/sign-and-notarize.sh '--identifier "$HERDR_ID" --timestamp -o runtime "$APP_HERDR" ||' \
        '--identifier "$HERDR_ID" --timestamp -o runtime --entitlements "$(set_file "$CORE_SET")" "$APP_HERDR" ||'
      ;;
    herdr-no-runtime)
      replace app/scripts/sign-and-notarize.sh '--identifier "$HERDR_ID" --timestamp -o runtime "$APP_HERDR" ||' \
        '--identifier "$HERDR_ID" --timestamp "$APP_HERDR" ||'
      ;;
    herdr-after-app)
      replace app/scripts/sign-and-notarize.sh '  run codesign --force --sign "$SIGN_AS" --timestamp -o runtime "$APP" || failed "codesign did not sign the app"
' '  run codesign --force --sign "$SIGN_AS" --timestamp -o runtime "$APP" || failed "codesign did not sign the app"
  run codesign --force --sign "$SIGN_AS" --identifier "$HERDR_ID" --timestamp -o runtime "$APP_HERDR"
'
      ;;
    herdr-strip)
      replace app/scripts/release.sh '  run app/scripts/make-app.sh "$CORE" "$REL/app" || failed "make-app.sh did not make the app"
' '  run app/scripts/make-app.sh "$CORE" "$REL/app" || failed "make-app.sh did not make the app"
  run strip "$APP_BUILT/Contents/MacOS/herdr-core"
'
      ;;
    hook-bare)
      replace app/scripts/sign-and-notarize.sh 'sign_core "$CORE_SET" "$APP_HOOK" "$HOOK_ID" ||' 'sign_core none "$APP_HOOK" "$HOOK_ID" ||'
      ;;
    hook-no-timestamp)
      replace app/scripts/sign-and-notarize.sh 'sign_core "$CORE_SET" "$APP_HOOK" "$HOOK_ID" ||' \
        'run codesign --force --sign "$SIGN_AS" --identifier "$HOOK_ID" -o runtime --entitlements "$(set_file "$CORE_SET")" "$APP_HOOK" ||'
      ;;
    hook-identifier)
      replace app/scripts/sign-and-notarize.sh 'sign_core "$CORE_SET" "$APP_HOOK" "$HOOK_ID" ||' 'sign_core "$CORE_SET" "$APP_HOOK" ||'
      ;;
    hook-strip)
      replace app/scripts/release.sh '  run_in core bun run build:darwin-arm64 || failed "bun did not build the core and cc-hook for darwin-arm64"
' '  run_in core bun run build:darwin-arm64 || failed "bun did not build the core and cc-hook for darwin-arm64"
  run strip "$HOOK"
'
      ;;
    # A copy of sign-and-notarize.sh whose zip breaks one rule after its own checks passed, against
    # one of the release's own checks of the zip, unpacked.
    zip-herdr-unhardened)
      replace app/scripts/sign-and-notarize.sh '  step "Zip the stapled app for the second Mac"
' '  codesign --force --sign "$SIGN_AS" --identifier "$HERDR_ID" --timestamp "$APP_HERDR" >/dev/null
  step "Zip the stapled app for the second Mac"
'
      ;;
    zip-herdr-entitled)
      replace app/scripts/sign-and-notarize.sh '  step "Zip the stapled app for the second Mac"
' '  codesign --force --sign "$SIGN_AS" --identifier "$HERDR_ID" --timestamp -o runtime --entitlements "$(set_file "$CORE_SET")" "$APP_HERDR" >/dev/null
  step "Zip the stapled app for the second Mac"
'
      ;;
    zip-herdr-changed)
      replace app/scripts/sign-and-notarize.sh '  step "Zip the stapled app for the second Mac"
' '  strip "$APP_HERDR"
  step "Zip the stapled app for the second Mac"
'
      ;;
    zip-herdr-replaced)
      replace app/scripts/sign-and-notarize.sh '  run codesign --force --sign "$SIGN_AS" --identifier "$HERDR_ID" --timestamp -o runtime "$APP_HERDR" ||
' '  printf "%s\n" "#!/usr/bin/env bash" "echo hc 0.0.1" >"$APP_HERDR"
  run codesign --force --sign "$SIGN_AS" --identifier "$HERDR_ID" --timestamp -o runtime "$APP_HERDR" ||
'
      ;;
    zip-hook-bare)
      replace app/scripts/sign-and-notarize.sh '  step "Zip the stapled app for the second Mac"
' '  codesign --force --sign "$SIGN_AS" --identifier "$HOOK_ID" --timestamp -o runtime "$APP_HOOK" >/dev/null
  step "Zip the stapled app for the second Mac"
'
      ;;
    zip-hook-stripped)
      replace app/scripts/sign-and-notarize.sh '  sign_core "$CORE_SET" "$APP_HOOK" "$HOOK_ID" ||' '  strip "$APP_HOOK"
  sign_core "$CORE_SET" "$APP_HOOK" "$HOOK_ID" ||'
      ;;
    zip-hook-replaced)
      replace app/scripts/sign-and-notarize.sh '  sign_core "$CORE_SET" "$APP_HOOK" "$HOOK_ID" ||' '  printf "%s\n" "#!/usr/bin/env bash" "echo Bun is a fast JavaScript runtime" >"$APP_HOOK"
  sign_core "$CORE_SET" "$APP_HOOK" "$HOOK_ID" ||'
      ;;
    zip-hook-after-app)
      replace app/scripts/sign-and-notarize.sh '  step "Zip the stapled app for the second Mac"
' '  codesign --force --sign "$SIGN_AS" --identifier "$HOOK_ID" --timestamp -o runtime --entitlements "$(set_file "$CORE_SET")" "$APP_HOOK" >/dev/null
  step "Zip the stapled app for the second Mac"
'
      ;;
    upload)
      replace app/scripts/release.sh 'the_release
finish 0' 'the_release
run curl -fsS -T "$REL/$ZIP" https://downloads.example.com/cc-for-mac/
finish 0'
      ;;
    secret)
      replace app/scripts/release.sh 'tidy() {
' 'tidy() {
  cat
  return
'
      ;;
    env)
      replace app/scripts/release.sh '  LOG="$REL/release.log"
' '  LOG="$REL/release.log"
  env >>"$LOG"
'
      ;;
    # A publish (CC-59), against the bites below only.
    publish-first)
      replace app/scripts/release.sh '  publish_releases_repo
  publish_tap_repo
  publish_tap_checkout
  publish_folder
  publish_cask
  publish_github_release
' '  publish_folder
  publish_cask
  publish_github_release
  publish_releases_repo
  publish_tap_repo
  publish_tap_checkout
'
      ;;
    publish-token)
      replace app/scripts/release.sh '  ask gh auth status --hostname github.com
' '  gh auth status --hostname github.com 2>&1 | tee -a "$LOG"
  ask gh auth status --hostname github.com
'
      ;;
    publish-unchecked-push)
      replace app/scripts/release.sh '    refused "git may not push to' '    : refused "git may not push to'
      ;;
  esac || return 1
  commit_and_push "a planted copy: $1"
}

# --- A dry run ---

echo "# A dry run, on Linux, with no Mac command at all"
mkdir -p "$work/shell" "$work/dry-home"
ln -s "$script_bash" "$work/shell/bash"
dry() { (cd "$repo" && env -i PATH="$work/shell:/usr/bin:/bin" HOME="$work/dry-home" "$script_bash" app/scripts/release.sh --dry-run "$@") >"$out" 2>&1; }
dry --no-mac-check
status=$?
check "it exits 0" [ "$status" = 0 ]
dry_line() { grep -n -m1 -F -- "$1" "$out" | cut -d: -f1; }
# after <line> <text>: the first line after that one holding the text.
after() { grep -n -F -- "$2" "$out" | awk -F: -v p="$1" '$1 > p { print $1; exit }'; }
dry_in_order() {
  local at=0 text next
  for text in "app/entitlements/core.set" "git status --porcelain" "git fetch origin main" "git rev-parse refs/remotes/origin/main" \
    "app/scripts/version.sh" "uname -m" "xcode-select -p" "bun --version" "sign-and-notarize.sh --prerequisites" \
    "bun install --frozen-lockfile" "bun run build:darwin-arm64" "core/dist/cc-core-darwin-arm64" \
    "core/dist/cc-hook-darwin-arm64 </dev/null" "bun tools/herdr-core/fetch.ts" \
    "app/scripts/make-app.sh core/dist/cc-core-darwin-arm64 build/release/0.1.0/app" "plutil -extract CFBundleShortVersionString" \
    "app/scripts/sign-and-notarize.sh --profile CC-for-Mac --entitlements allow-jit --out build/release/0.1.0/signing" \
    "--identifier com.commitcycle.mac.herdr-core --timestamp -o runtime '<run folder>" \
    "--identifier com.commitcycle.mac.hook --timestamp -o runtime --entitlements" \
    "--identifier com.commitcycle.mac.core --timestamp -o runtime --entitlements" "--timestamp -o runtime '<run folder>/CC for Mac.app'" \
    "notarytool submit" "stapler staple" "spctl -a -vvv" "shasum -a 256 build/release/0.1.0/signing/CC-for-Mac.zip" \
    "ditto -x -k build/release/0.1.0/signing/CC-for-Mac.zip" \
    "codesign --display --entitlements - --verbose=2 '<a folder of its own>/CC for Mac.app/Contents/MacOS/herdr-core'" \
    "codesign --display --entitlements - --verbose=2 '<a folder of its own>/CC for Mac.app/Contents/MacOS/cc-hook'" \
    "codesign --display --entitlements - --verbose=2 '<a folder of its own>/CC for Mac.app/Contents/MacOS/cc-core'" \
    "otool -l '<a folder of its own>/CC for Mac.app/Contents/MacOS/cc-hook' | grep -A 3 'segname __BUN'" \
    "otool -l '<a folder of its own>/CC for Mac.app/Contents/MacOS/cc-core' | grep -A 3 'segname __BUN'" \
    "MacOS/herdr-core' --version   # hc " "MacOS/cc-hook' </dev/null   # prints nothing, and exits 0" \
    "codesign --verify --strict --verbose=2 '<a folder of its own>/CC for Mac.app'" \
    "xcrun stapler validate '<a folder of its own>" "spctl -a -vvv -t execute '<a folder of its own>" \
    "mv build/release/0.1.0/signing/CC-for-Mac.zip build/release/0.1.0/CC-for-Mac-0.1.0.zip" "shasum -a 256 -c CC-for-Mac-0.1.0.zip.sha256"; do
    next="$(after "$at" "$text")"
    if [ -z "$next" ]; then
      echo "# not found in order: $text"
      return 1
    fi
    at="$next"
  done
}
check "it prints the whole release, in order: the refusals, the prerequisites, the core and cc-hook, herdr-core's fetch, the app, sign-and-notarize.sh's own commands, the zip checked, the zip moved" dry_in_order
dry_commands() { grep -E '^ *\$ ' "$out"; }
dry_never_deep() { ! dry_commands | found -E -- '(^| )--deep( |$)'; }
check "no command it prints has --deep" dry_never_deep
dry_core_first() {
  local app
  app="$(dry_line "--timestamp -o runtime '<run folder>/CC for Mac.app'")"
  [ "$(dry_line "--identifier com.commitcycle.mac.herdr-core --timestamp -o runtime")" -lt "$app" ] &&
    [ "$(dry_line "--identifier com.commitcycle.mac.hook --timestamp -o runtime")" -lt "$app" ] &&
    [ "$(dry_line "--identifier com.commitcycle.mac.core --timestamp -o runtime")" -lt "$app" ]
}
check "it signs herdr-core, cc-hook and the core before the app, each with --timestamp and -o runtime" dry_core_first
dry_no_upload() { ! dry_commands | found -E -- '(^|[ (])(curl|wget|scp|sftp|rsync|ssh|ftp|gh|aws|gsutil|rclone|az|s3cmd) |git push'; }
check "it prints no upload" dry_no_upload
dry_no_strip() { ! dry_commands | found -E -- '(^|[ (])(strip|lipo|install_name_tool|bitcode_strip) '; }
check "it prints no strip" dry_no_strip
dry_writes_nothing() { [ ! -d "$repo/build/release" ] || [ -z "$(find "$repo/build/release" -newer "$out" -print -quit)" ]; }
check "it writes nothing" dry_writes_nothing
dry
status=$?
check "without --mac-check or --no-mac-check: exit 0, and it says a release would refuse" \
  eval '[ "$status" = 0 ] && says "a release refuses without --mac-check <report.md> or --no-mac-check"'
fresh
release -- --dry-run --no-mac-check
dry_calls_nothing() { [ "$status" = 0 ] && ! grep -vE '^git (-C [^ ]+ )?(rev-parse|status --porcelain)( |$)' "$state/calls.log" | found .; }
check "with every stand-in on PATH, a dry run calls none but the git rev-parse and status sign-and-notarize.sh --dry-run reads" dry_calls_nothing
check "  and writes nothing" nothing_written
release -- --dry-run --no-mac-check --identity "abcd-efgh-ijkl-mnop"
check "a dry run refuses an identity with the shape of a password too: exit 64, and the value is not shown" \
  eval '[ "$status" = 64 ] && lacks "$out" "abcd-efgh-ijkl-mnop"'

# --- Refusals ---

echo "# Refusals before anything is built: exit 64, nothing built, nothing written"
refused_case() {
  local label="$1" expect="$2" before="$failures"
  shift 2
  release "$@"
  check "$label: exit 64" [ "$status" = 64 ]
  check "$label: it says refused: … $expect" eval 'grep -E "^(release: |refused: )" "$out" | found -F -- "$expect"'
  check "$label: nothing is built or signed" nothing_built
  check "$label: nothing is written" nothing_written
  show_on_failure "$before"
}
fresh
refused_case "no --mac-check and no --no-mac-check" "the release has no Mac check: give --mac-check <report.md>"
refused_case "both" "give one of them" -- --no-mac-check --mac-check "$fixture/none.md"
refused_case "an identity with the shape of a password" "give names, never a secret" -- --no-mac-check --identity "abcd-efgh-ijkl-mnop"
check "  and the value is not shown" lacks "$out" "abcd-efgh-ijkl-mnop"
refused_case "a profile with the shape of a machine key" "give names, never a secret" -- --no-mac-check --profile "ccm_live_9f8e7d6c5b4a3210zz"
check "  and the value is not shown" lacks "$out" "ccm_live_9f8e7d6c5b4a3210zz"
refused_case "no such argument" "no such argument: --password" -- --no-mac-check --password hunter2
echo "a change" >>"$tree/core/package.json"
refused_case "a change not committed" "the tree has changes that are not committed" -- --no-mac-check
fixture_git checkout -q -- core/package.json
echo "a file" >"$tree/notes.txt"
refused_case "an untracked file" "the tree has changes that are not committed" -- --no-mac-check
rm -f "$tree/notes.txt"
echo "# a commit main does not have" >>"$tree/app/entitlements/core.set"
fixture_git commit -q -am "a commit main does not have"
refused_case "a HEAD that is not origin/main" "and origin/main is" -- --no-mac-check
fixture_git reset -q --hard origin/main
replace app/entitlements/core.set $'\ncore-allow-jit\n' $'\ncore-risk-library-validation\n' && commit_and_push "core.set names a risk"
refused_case "core.set names a core-risk-* set" "a release never signs the core with a risk" -- --no-mac-check
fresh
replace app/entitlements/core.set $'\ncore-allow-jit\n' $'\ncore-no-such-set\n' && commit_and_push "core.set names no file"
refused_case "core.set names a set with no file" "there is no app/entitlements/core-no-such-set.plist" -- --no-mac-check
fresh
fixture_git clone -q --depth 1 "file://$fixture/origin.git" "$fixture/shallow" 2>/dev/null
(cd "$fixture/shallow" && env -i PATH="$bin:/usr/bin:/bin" HOME="$home" STANDIN_STATE="$state" STANDIN_PYTHON="$python" \
  "$script_bash" app/scripts/release.sh --no-mac-check) >"$out" 2>&1
status=$?
check "a shallow clone: exit 64, as its count of commits is short" eval '[ "$status" = 64 ] && says "this is a shallow clone"'

echo "# The Mac check: only a passing run of tools/mac-check.sh --app-steps at HEAD"
fresh
for case in "failed|the Mac check failed a step: check-no-keys, and skipped zip" \
  "skipped|the Mac check skipped a step, and a skip is not a pass: zip" \
  "no-app-steps|the Mac check is a run without --app-steps" \
  "dirty|the Mac check ran on a tree with changes not committed"; do
  mac_check "${case%%|*}"
  refused_case "a report that ${case%%|*}" "${case#*|}" -- --mac-check "$report"
done
mac_check passing another
refused_case "a passing report that names another commit" "the Mac check names another commit" -- --mac-check "$report"
refused_case "no report there" "there is no report to read" -- --mac-check "$fixture/nowhere/report.md"
printf '%s\n' "# Notes" "- Commit: $(fixture_git rev-parse HEAD) on main" >"$fixture/notes.md"
refused_case "a file that is no report of tools/mac-check.sh" "is not a report of tools/mac-check.sh" -- --mac-check "$fixture/notes.md"
mac_check passing
grep -v '`zip`' "$report" >"$fixture/short.md"
refused_case "a report that lacks a step" "lacks the row of a step tools/mac-check.sh runs at HEAD: zip" -- --mac-check "$fixture/short.md"
sed 's/| `zip`: Zip the app | passed |/| `zip`: Zip the app | skipped |/' "$report" >"$fixture/edited.md"
refused_case "a report edited to skip a step it passed" "a skip is not a pass: zip" -- --mac-check "$fixture/edited.md"
sed "s/ · $steps passed, 0 failed, 0 skipped · exit 0\`/ · $((steps - 1)) passed, 0 failed, 1 skipped · exit 2\`/" "$report" >"$fixture/summary.md"
check "the planted summary differs from the report's own" eval '! cmp -s "$report" "$fixture/summary.md"'
refused_case "a report whose summary is not its rows'" "the Mac check's rows and its summary disagree" -- --mac-check "$fixture/summary.md"

# --- Blocked ---

echo "# What only the owner can supply: blocked, exit 3, the prerequisite named, nothing built"
blocked_says() { grep -E '^blocked: ' "$out" | found -F -- "$1"; }
blocked_case() {
  local label="$1" expect="$2" before="$failures"
  shift 2
  fresh
  if [ "${NO_BUN:-0}" = 1 ]; then rm -f "$bin/bun"; fi
  release "$@"
  check "$label: exit 3" [ "$status" = 3 ]
  check "$label: it says blocked: … $expect" blocked_says "$expect"
  check "$label: nothing is built or signed" nothing_built
  check "$label: the report says blocked" eval 'has "$rel/report.md" "Blocked, not failed: " && no_zip'
  show_on_failure "$before"
}
blocked_case "not a Mac" "this is not an Apple silicon Mac (Linux arm64)" STANDIN_OS=Linux -- --no-mac-check
blocked_case "under Rosetta" "this is not an Apple silicon Mac (Darwin x86_64)" STANDIN_ARCH=x86_64 -- --no-mac-check
blocked_case "no Xcode command-line tools" "Xcode's command-line tools are not installed" STANDIN_NO_XCODE=1 -- --no-mac-check
blocked_case "no swift" "xcrun cannot find swift" STANDIN_NO_TOOL=swift -- --no-mac-check
NO_BUN=1 blocked_case "no bun" "bun 1.4.4 is not installed, or not on PATH" -- --no-mac-check
blocked_case "another bun" "core/package.json pins bun 1.4.4, and this Mac has bun 1.3.9" STANDIN_BUN=1.3.9 -- --no-mac-check
blocked_case "no Developer ID identity" "no Developer ID Application identity" STANDIN_IDENTITIES=none -- --no-mac-check
blocked_case "no notary profile" "notarytool cannot use the keychain profile \"CC-for-Mac\"" STANDIN_PROFILE=Another -- --no-mac-check
blocked_case "the profile named is not there" "notarytool cannot use the keychain profile \"Mine\"" -- --no-mac-check --profile Mine
blocked_case "no notarytool" "xcrun cannot find notarytool" STANDIN_NO_TOOL=notarytool -- --no-mac-check

# --- A full release ---

echo "# A full release: the core, the app, signed inside out, notarized, stapled, zipped, checked"
fresh
before="$failures"
if [ -n "$PLANT" ]; then
  echo "# on a planted copy that breaks a rule: $PLANT"
  plant "$PLANT" || not_ok "the plant $PLANT did not take"
fi
mac_check passing
build="$(fixture_git rev-list --count HEAD)"
release "${ENV_SECRETS[@]}" -- --mac-check "$report"
check "it exits 0" [ "$status" = 0 ]
check "it signs herdr-core, cc-hook and the core before the app, and nothing inside the app after it" core_before_app
check "it never signs with --deep" never_deep
check "every Developer ID signing has --timestamp and -o runtime" every_signing_hardened
check "the core, cc-hook and herdr-core are each signed with an identifier of their own" cores_have_own_identifier
check "herdr-core is signed with no entitlements" herdr_core_bare
check "cc-hook is signed with the core's set" hook_has_core_set
check "it never strips the core, cc-hook or herdr-core: each in the signed app is the one bun built or fetch.ts fetched" never_strips
check "nothing leaves the Mac but the one submission to Apple's notary service" nothing_uploaded
check "notarytool is given the profile's name, and never a password, an Apple ID or a key" names_only
check "no secret shape it was given or shown reaches what it writes or prints" no_secrets
check "the core and cc-hook start with HOME, PATH and TMPDIR alone, and nothing of the release's environment" core_env_bare
in_order() {
  local at=0 pattern line
  for pattern in '^git fetch origin main' '^bun --version' '^security find-identity' '^xcrun notarytool history' \
    '^bun install --frozen-lockfile' '^bun run build:darwin-arm64' '^bun tools/herdr-core/fetch.ts$' \
    '^swift build .* --product CCForMac' \
    '^codesign --force --sign - --identifier com.commitcycle.mac.herdr-core .*/build/release/0.1.0/app/CC for Mac.app/Contents/MacOS/herdr-core$' \
    '^codesign --force --sign - --identifier com.commitcycle.mac.hook .*/build/release/0.1.0/app/CC for Mac.app/Contents/MacOS/cc-hook$' \
    '^codesign --force --sign - --identifier com.commitcycle.mac.core .*/build/release/0.1.0/app/CC for Mac.app/Contents/MacOS/cc-core$' \
    '^codesign --force --sign - .*/build/release/0.1.0/app/CC for Mac.app$' \
    '^codesign --force --sign 2222222222222222222222222222222222222222 --identifier com.commitcycle.mac.herdr-core --timestamp -o runtime .*/signing/CC for Mac.app/Contents/MacOS/herdr-core$' \
    '^codesign --force --sign 2222222222222222222222222222222222222222 --identifier com.commitcycle.mac.hook .*core-allow-jit.plist .*/signing/CC for Mac.app/Contents/MacOS/cc-hook$' \
    '^codesign --force --sign 2222222222222222222222222222222222222222 --identifier com.commitcycle.mac.core .*core-allow-jit.plist .*/signing/CC for Mac.app/Contents/MacOS/cc-core$' \
    '^codesign --force --sign 2222222222222222222222222222222222222222 --timestamp -o runtime .*/signing/CC for Mac.app$' \
    '^xcrun notarytool submit ' '^xcrun stapler staple ' '^spctl -a -vvv -t execute .*/signing/CC for Mac.app$' \
    '^ditto -c -k --keepParent .*/signing/CC-for-Mac.zip$' '^shasum -a 256 .*/signing/CC-for-Mac.zip$' '^ditto -x -k ' \
    '^codesign --display --entitlements - --verbose=2 .*/unpacked/CC for Mac.app/Contents/MacOS/herdr-core$' \
    '^codesign --display --entitlements - --verbose=2 .*/unpacked/CC for Mac.app/Contents/MacOS/cc-hook$' \
    '^codesign --display --entitlements - --verbose=2 .*/unpacked/CC for Mac.app/Contents/MacOS/cc-core$' \
    '^otool -l .*/unpacked/CC for Mac.app/Contents/MacOS/cc-hook$' '^otool -l .*/unpacked/CC for Mac.app/Contents/MacOS/cc-core$' \
    '^codesign --verify --strict --verbose=2 .*/unpacked/CC for Mac.app$' '^xcrun stapler validate .*/unpacked/' \
    '^spctl -a -vvv -t execute .*/unpacked/CC for Mac.app$' '^shasum -a 256 -c CC-for-Mac-0.1.0.zip.sha256$'; do
    line="$(calls | sed -n "$((at + 1)),\$p" | grep -nE -m1 -- "$pattern" | cut -d: -f1)"
    if [ -z "$line" ]; then
      echo "# not called in order: $pattern"
      return 1
    fi
    at=$((at + line))
  done
}
check "the calls come in order: git fetch, prerequisites, the core and cc-hook, herdr-core's fetch, the app, herdr-core, cc-hook and the core signed, then the app, notarytool, stapler, spctl, the zip, the zip unpacked and checked" in_order
writes_all() {
  [ -s "$rel/CC-for-Mac-0.1.0.zip" ] && [ -s "$rel/CC-for-Mac-0.1.0.zip.sha256" ] && [ -s "$rel/report.md" ] &&
    [ -s "$rel/release.log" ] && [ -s "$rel/mac-check.md" ] && [ -s "$rel/signing/report.md" ]
}
check "build/release/0.1.0/ holds the zip, its SHA-256, report.md, release.log, mac-check.md and sign-and-notarize.sh's run" writes_all
sums_check() { (cd "$rel" && sha256sum -c CC-for-Mac-0.1.0.zip.sha256 >/dev/null 2>&1) && grep -qE '^[0-9a-f]{64}  CC-for-Mac-0\.1\.0\.zip$' "$rel/CC-for-Mac-0.1.0.zip.sha256"; }
check "the SHA-256 file reads back with sha256sum -c" sums_check
zip_is_stapled() {
  local app
  app="$(sed -n 's/^a zip of //p' "$rel/CC-for-Mac-0.1.0.zip")"
  [ "$app" = "$rel/signing/CC for Mac.app" ] && [ -f "$state/stapled-$(printf '%s' "$app" | sed 's|/|%|g')" ]
}
check "the zip is the stapled app sign-and-notarize.sh checked" zip_is_stapled
versions_written() {
  [ "$("$python" -I -c 'import plistlib, sys; p = plistlib.load(open(sys.argv[1], "rb")); print(p["CFBundleShortVersionString"], p["CFBundleVersion"])' "$rel/signing/CC for Mac.app/Contents/Info.plist")" = "0.1.0 $build" ]
}
check "the app carries core/package.json's version, 0.1.0, and the count of commits at HEAD" versions_written
report_says() {
  has "$rel/report.md" "- Version: 0.1.0, build $build " &&
    has "$rel/report.md" "- The core's entitlements: core-allow-jit, from app/entitlements/core.set; cc-hook's the same, and herdr-core's none" &&
    has "$rel/report.md" "- herdr-core: hc 0.1.23, as tools/herdr-proof/pins.json pins it, fetched and checked by tools/herdr-core/fetch.ts" &&
    has "$rel/report.md" "- The Mac check: tools/mac-check.sh --app-steps at $(fixture_git rev-parse HEAD), $steps steps, each passed" &&
    has "$rel/report.md" "- The submission: 5e1f0c2a-0000-4000-8000-00000000cc03, Accepted" &&
    has "$rel/report.md" "- The app's CDHash: c0ffee00c0ffee00c0ffee00c0ffee00c0ffee00" &&
    grep -qE '^\| [0-9]+ \| `app/scripts/sign-and-notarize.sh --profile CC-for-Mac --entitlements allow-jit --out build/release/0.1.0/signing .*` \| 0 \|$' "$rel/report.md" &&
    grep -qE '^\| [0-9]+ \| `\(cd core && bun run build:darwin-arm64\)` \| 0 \|$' "$rel/report.md"
}
check "report.md names the version, the sets, herdr-core, the Mac check, the submission and the CDHash, and every command with its exit status" report_says
check "it prints the line to send back, last" last_line_is '^release 0\.1\.0 \(build '"$build"'\) · [0-9a-f]{7} · macOS 27\.1 · Xcode 27\.3 · Mac check '"$steps"' passed · core: core-allow-jit · herdr-core 0\.1\.23 · notarized, stapled, Notarized Developer ID, hello answered · sha256 [0-9a-f]{64} · exit 0$'
show_on_failure "$before"
release -- --no-mac-check
check "the same version again: exit 64, as a version is released once" eval '[ "$status" = 64 ] && says "already holds CC-for-Mac-0.1.0.zip"'
before="$failures"
release -- --publish "${REPOS[@]}"
check "and --publish puts the release it made where the owner names: exit 0" [ "$status" = 0 ]
publishes_this_release() {
  local sha
  sha="$(cut -d' ' -f1 "$rel/CC-for-Mac-0.1.0.zip.sha256")"
  [ -n "$sha" ] && has "$rel/Casks/cc-for-mac.rb" "  sha256 \"$sha\"" &&
    tap_git show main:Casks/cc-for-mac.rb | cmp -s - "$rel/Casks/cc-for-mac.rb" &&
    grep -qxF "CC-for-Mac-0.1.0.zip $sha" "$state/gh/releases/example-owner%cc-for-mac-releases/v0.1.0.assets" &&
    has "$rel/publish.md" "- Version: 0.1.0, build $build, released from $(fixture_git rev-parse HEAD) with its Mac check, as its report.md says"
}
check "  the GitHub release holds the zip it made, and the tap the cask that names the zip's SHA-256" publishes_this_release
check "  no secret shape reaches what the release or the publish writes or prints" no_secrets
show_on_failure "$before"

# --- Failed steps ---

echo "# A step that fails: exit 1, and no zip"
failed_case() {
  local label="$1" expect="$2" before="$failures"
  shift 2
  fresh
  if [ -n "${NEEDS:-}" ]; then echo "$NEEDS" >"$state/core-needs"; fi
  release "$@"
  check "$label: exit 1" [ "$status" = 1 ]
  check "$label: it says failed: … $expect" eval 'grep -E "^failed: " "$out" | found -F -- "$expect"'
  check "$label: no zip" no_zip
  show_on_failure "$before"
}
failed_case "git fetch fails" "git fetch origin main failed" STANDIN_FAIL=git-fetch -- --no-mac-check
check "  and nothing is written" nothing_written
failed_case "bun cannot build the core" "bun did not build the core and cc-hook for darwin-arm64" STANDIN_FAIL=bun-build -- --no-mac-check
check "  and the report says where" has "$rel/report.md" "| 6. Build the core and cc-hook for darwin-arm64 | failed: bun did not build the core and cc-hook for darwin-arm64 |"
failed_case "swift cannot build the app" "make-app.sh did not make the app" STANDIN_FAIL=swift -- --no-mac-check
failed_case "Apple finds the app Invalid" "sign-and-notarize.sh failed" STANDIN_NOTARY=Invalid -- --no-mac-check
failed_case "Gatekeeper rejects the app" "sign-and-notarize.sh failed" STANDIN_SPCTL=reject -- --no-mac-check
failed_case "the zip does not unpack" "ditto could not unpack the zip" STANDIN_FAIL=ditto-x -- --no-mac-check
NEEDS="allow-jit allow-unsigned-executable-memory" failed_case "the core needs more than core.set's set gives it" \
  "sign-and-notarize.sh failed" -- --no-mac-check

failed_case "fetch.ts refuses what it fetched" "tools/herdr-core/fetch.ts did not fetch herdr-core" STANDIN_FAIL=herdr-fetch -- --no-mac-check
check "  and the report says why" has "$rel/report.md" "refused: executable checksum: the download is not the pinned herdr-core"
check "  and make-app.sh never ran" not_called '^swift build'
failed_case "bun builds the core, and not cc-hook" "bun did not build the core and cc-hook for darwin-arm64" STANDIN_FAIL=hook-build -- --no-mac-check

echo "# The zip, unpacked, breaks a rule sign-and-notarize.sh checked before it zipped: exit 1, it says which, and no zip"
# zip_case <label> <what the release says> <plant>: a release on a planted copy of
# sign-and-notarize.sh, caught by one of the release's own checks of the zip.
zip_case() {
  local label="$1" expect="$2" kind="$3" before="$failures"
  fresh
  if ! plant "$kind"; then
    not_ok "$label: the plant $kind did not take"
    return
  fi
  release -- --no-mac-check
  check "$label: exit 1" [ "$status" = 1 ]
  check "$label: it says failed: … $expect" eval 'grep -E "^failed: " "$out" | found -F -- "$expect"'
  check "$label: no zip" no_zip
  show_on_failure "$before"
}
zip_case "herdr-core signed again without the hardened runtime" \
  "herdr-core in the zip lacks its own identifier (com.commitcycle.mac.herdr-core), the hardened runtime, the Developer ID or the timestamp" zip-herdr-unhardened
zip_case "herdr-core signed again with entitlements" "herdr-core in the zip carries entitlements" zip-herdr-entitled
zip_case "herdr-core changed after it was signed" "herdr-core in the zip does not verify" zip-herdr-changed
zip_case "a herdr-core that is not the pinned one" "herdr-core in the zip does not say it is hc " zip-herdr-replaced
zip_case "cc-hook signed again without the core's set" "cc-hook in the zip does not hold exactly the entitlements of core-allow-jit" zip-hook-bare
zip_case "cc-hook stripped before it was signed" "cc-hook in the zip has no __BUN segment: it was stripped" zip-hook-stripped
zip_case "a cc-hook that prints" "cc-hook in the zip does not run as its contract says" zip-hook-replaced
zip_case "cc-hook signed again after the app" "the app in the zip does not verify" zip-hook-after-app

echo "# Versions that disagree once built: exit 64, and no zip"
fresh
release STANDIN_CORE_VERSION=0.2.0 -- --no-mac-check
check "a core that answers another version: exit 64" eval '[ "$status" = 64 ] && says "versions that disagree: core/package.json says 0.1.0, and the core built from it answers hello with 0.2.0" && no_zip'
fresh
replace app/scripts/make-app.sh '"$package/scripts/version.sh" --write "$app/Contents/Info.plist"' ':' && commit_and_push "make-app.sh writes no version"
release -- --no-mac-check
check "an app that carries no version: exit 64" eval '[ "$status" = 64 ] && says "versions that disagree: the app make-app.sh made carries CFBundleShortVersionString none and CFBundleVersion none" && no_zip'

# --- Ctrl-C, SIGTERM and the terminal closing ---

# gone <pid file>: that process has ended. A zombie has ended too: its parent was ended with it, and
# what reaps it here may not.
gone() {
  local state
  state="$(ps -o stat= -p "$(cat "$1")" 2>/dev/null)"
  [ -z "$state" ] || [ "${state#Z}" != "$state" ]
}
# interrupted <signal> <status>: a release ended by a signal to its process group, as a terminal
# sends Ctrl-C or SIGHUP to the command it runs, while the core builds.
interrupted() {
  local signal="$1" want="$2" pid waited=0 stopped=""
  echo "# SIG$signal while the core builds"
  fresh
  before=$failures
  mkdir -p "$fixture/tmp"
  # A background job of a script ignores SIGINT, unless job control puts it in a group of its own,
  # as a terminal runs a command. A test that was itself started from a background job begins
  # with SIGINT and SIGQUIT ignored, which the run would inherit and could not trap: perl puts
  # both back to their defaults before it starts the run (CC-66).
  set -m
  (cd "$tree" && exec env -i PATH="$bin:/usr/bin:/bin" HOME="$home" TMPDIR="$fixture/tmp" STANDIN_STATE="$state" \
    STANDIN_PYTHON="$python" STANDIN_HANG=bun-build /usr/bin/perl -e '$SIG{INT} = $SIG{QUIT} = "DEFAULT"; exec { $ARGV[0] } @ARGV or die "exec: $!\n"' \
    "$script_bash" app/scripts/release.sh --no-mac-check) >"$out" 2>&1 &
  pid=$!
  set +m
  while [ ! -s "$state/hanging" ] && [ "$waited" -lt 600 ]; do
    sleep 0.1
    waited=$((waited + 1))
  done
  check "the core's build started" [ -s "$state/hanging" ]
  kill "-$signal" -- "-$pid" 2>/dev/null
  waited=0
  while kill -0 "$pid" 2>/dev/null; do
    if [ "$waited" -ge 300 ]; then
      stopped=1
      kill -KILL -- "-$pid" 2>/dev/null || kill -KILL "$pid" 2>/dev/null
      [ ! -s "$state/hanging" ] || kill -KILL "$(cat "$state/hanging")" 2>/dev/null
      break
    fi
    sleep 0.1
    waited=$((waited + 1))
  done
  wait "$pid"
  status=$?
  check "it ended within 30 s of SIG$signal" [ -z "$stopped" ]
  check "it answers $want" [ "$status" = "$want" ]
  check "report.md says SIG$signal ended it, and at which step" \
    has "$rel/report.md" "SIG$signal ended it at 6. Build the core and cc-hook for darwin-arm64: run it again."
  check "it prints the line to send back, last" last_line_is " · SIG$signal ended it at 6\\. Build the core and cc-hook for darwin-arm64 · exit $want\$"
  check "nothing was signed, and there is no zip" eval '[ -z "$(signings)" ] && [ ! -e "$rel/CC-for-Mac-0.1.0.zip" ]'
  check "the core's build is gone" gone "$state/hanging"
  check "the release's own temporary folder is gone" eval '[ -z "$(ls -A "$fixture/tmp")" ]'
  show_on_failure "$before"
}
interrupted INT 130
interrupted TERM 143
interrupted HUP 129

# --- Publishing (CC-59) ---

echo "# Publishing: a dry run lists every command of a publish, in order, and runs none"
dry --publish "${REPOS[@]}"
status=$?
check "it exits 0" [ "$status" = 0 ]
publish_in_order() {
  local at=0 text next
  for text in "git status --porcelain" "gh --version" "bun --version" "app/scripts/version.sh" \
    "bun tools/release/cask.ts build/release/0.1.0 --releases-repo example-owner/cc-for-mac-releases --check" \
    "gh auth status --hostname github.com" \
    "gh repo view example-owner/cc-for-mac-releases --json nameWithOwner,visibility,isArchived,isEmpty,viewerPermission,defaultBranchRef" \
    "git config --get remote.origin.url" \
    "gh release view v0.1.0 --repo example-owner/cc-for-mac-releases --json tagName,isDraft --jq .isDraft" \
    "gh repo view example-owner/homebrew-tap --json" \
    "gh repo clone example-owner/homebrew-tap build/tap/example-owner/homebrew-tap" \
    "git -C build/tap/example-owner/homebrew-tap config --get remote.origin.url" \
    "git -C build/tap/example-owner/homebrew-tap status --porcelain" \
    "git -C build/tap/example-owner/homebrew-tap symbolic-ref --short HEAD" \
    "git -C build/tap/example-owner/homebrew-tap fetch origin" \
    "git -C build/tap/example-owner/homebrew-tap rev-list --count 'refs/remotes/origin/<branch>..HEAD'" \
    "git -C build/tap/example-owner/homebrew-tap merge --ff-only" \
    "git -C build/tap/example-owner/homebrew-tap var GIT_AUTHOR_IDENT" \
    "git -C build/tap/example-owner/homebrew-tap push --dry-run origin 'HEAD:<branch>'" \
    "bun tools/release/cask.ts build/release/0.1.0 --releases-repo example-owner/cc-for-mac-releases --out build/release/0.1.0/Casks/cc-for-mac.rb" \
    "gh release create v0.1.0 build/release/0.1.0/CC-for-Mac-0.1.0.zip build/release/0.1.0/CC-for-Mac-0.1.0.zip.sha256 --repo example-owner/cc-for-mac-releases --title 'CC for Mac 0.1.0'" \
    "cp build/release/0.1.0/Casks/cc-for-mac.rb build/tap/example-owner/homebrew-tap/Casks/cc-for-mac.rb" \
    "git -C build/tap/example-owner/homebrew-tap add Casks/cc-for-mac.rb" \
    "git -C build/tap/example-owner/homebrew-tap commit -q -m 'cc-for-mac 0.1.0'" \
    "git -C build/tap/example-owner/homebrew-tap push origin 'HEAD:<branch>'"; do
    next="$(after "$at" "$text")"
    if [ -z "$next" ]; then
      echo "# not found in order: $text"
      return 1
    fi
    at="$next"
  done
}
check "it prints every command of a publish, in order: each check, then the cask, the GitHub release, and the push to the tap" publish_in_order
# Every check comes before the first command that publishes.
checks_first() {
  local first
  first="$(dry_line "\$ gh release create ")"
  [ -n "$first" ] && [ "$(dry_line "push --dry-run origin")" -lt "$first" ] &&
    [ "$(dry_line "gh release view v0.1.0")" -lt "$first" ] && [ "$(dry_line "git -C build/tap/example-owner/homebrew-tap status --porcelain")" -lt "$first" ] &&
    [ "$(dry_commands | grep -cE 'gh release create |push origin ')" = 2 ]
}
check "every check comes before the GitHub release, and only the release and the one push publish" checks_first
check "it says it runs none of it, and publishes nothing" eval 'says "None of it runs, nothing is written, and nothing is published." && says "A dry run publishes nothing: no release, no tag, and nothing pushed to the tap."'
dry_publish_writes_nothing() { dry_writes_nothing && { [ ! -d "$repo/build/tap" ] || [ -z "$(find "$repo/build/tap" -newer "$out" -print -quit)" ]; }; }
check "it writes nothing" dry_publish_writes_nothing
fresh
release -- --dry-run --publish "${REPOS[@]}"
check "with every stand-in on PATH, a dry run of a publish calls nothing at all, and writes nothing" \
  eval '[ "$status" = 0 ] && [ ! -s "$state/calls.log" ] && [ ! -e "$tree/build" ]'
check "  and says the release it would publish is not made yet" says "build/release/0.1.0/ holds no CC-for-Mac-0.1.0.zip yet: a publish refuses until a release is made"

# a_release: the release the recorded folder holds, as release.sh leaves it, in the checkout.
a_release() { mkdir -p "$tree/build/release" && cp -Rp "$repo/tools/release/fixtures/release/0.1.0" "$tree/build/release/"; }
# tap_checkout: the tap's checkout, as a publish clones it into build/tap/.
tap_checkout() {
  tap_dir="$tree/build/tap/example-owner/homebrew-tap"
  GIT_CONFIG_NOSYSTEM=1 HOME="$home" git clone -q https://github.com/example-owner/homebrew-tap.git "$tap_dir"
}
tap_dir_git() { GIT_CONFIG_NOSYSTEM=1 HOME="$home" git -C "$tree/build/tap/example-owner/homebrew-tap" "$@"; }
# Nothing published: no GitHub release made, no push but a dry run, and the tap as the fixture made it.
nothing_published() {
  not_called '^gh release create' && not_called '^git( -[Cc] [^ ]+)* push( -[a-z]+)* origin' &&
    [ "$(tap_git rev-list --count main)" = 1 ]
}
nothing_beside() { [ ! -e "$rel/publish.md" ] && [ ! -e "$rel/publish.log" ] && [ ! -e "$rel/Casks" ]; }
publish_refused() {
  local label="$1" expect="$2" before="$failures"
  shift 2
  release "$@"
  check "$label: exit 64" [ "$status" = 64 ]
  check "$label: it says why: … $expect" eval 'grep -E "^(release: |refused: )" "$out" | found -F -- "$expect"'
  check "$label: nothing is published" nothing_published
  check "$label: nothing is written beside the release" nothing_beside
  show_on_failure "$before"
}

echo "# Publishing refuses, before anything is published: exit 64, its words, nothing written beside the release"
fresh
a_release
publish_refused "--publish with no --releases-repo" "--publish needs --releases-repo <owner/name>" -- --publish --tap example-owner/tap
publish_refused "--publish with no --tap" "--publish needs --tap <owner/name>" -- --publish --releases-repo example-owner/cc-for-mac-releases
publish_refused "--releases-repo and --tap without --publish" "nothing is published without --publish" -- "${REPOS[@]}"
publish_refused "--publish with a release's own flag" "it takes no --no-mac-check" -- --publish --no-mac-check "${REPOS[@]}"
publish_refused "--publish with --identity" "it takes no --identity" -- --publish --identity "Developer ID Application: Example" "${REPOS[@]}"
publish_refused "a releases repository that is not <owner>/<name>" "--releases-repo \"example-owner\" is not <owner>/<name>" \
  -- --publish --releases-repo example-owner --tap example-owner/tap
publish_refused "a tap that is not <owner>/<name>" "--tap \"-example/tap\" is not <owner>/<name>" \
  -- --publish --releases-repo example-owner/cc-for-mac-releases --tap -example/tap
publish_refused "a tap named homebrew- and nothing more" "--tap \"example-owner/homebrew-\" is not <owner>/<name>" \
  -- --publish --releases-repo example-owner/cc-for-mac-releases --tap example-owner/homebrew-
publish_refused "a repository with the shape of a GitHub token" "a repository's name has the shape of a secret" \
  -- --publish --releases-repo example-owner/ghp_Ab12Cd34Ef56Gh78Ij90 --tap example-owner/tap
check "  and the value is not shown" lacks "$out" "ghp_Ab12Cd34Ef56Gh78Ij90"
publish_refused "a dry run refuses as a publish does" "--publish needs --tap <owner/name>" -- --dry-run --publish --releases-repo example-owner/cc-for-mac-releases
publish_refused "gh not signed in" "gh is not signed in to github.com: gh auth login" STANDIN_GH_AUTH=out -- --publish "${REPOS[@]}"
mkdir -p "$(dirname "$the_release")" && echo false >"$the_release"
publish_refused "a release that exists" "example-owner/cc-for-mac-releases already has a release v0.1.0: a version is published once" -- --publish "${REPOS[@]}"
echo true >"$the_release"
publish_refused "a draft release that exists" "already has a release v0.1.0, a draft, which an earlier publish may have left" -- --publish "${REPOS[@]}"
rm -f "$the_release"
tap_checkout
echo "a note" >"$tap_dir/notes.txt"
publish_refused "a tap checkout that is dirty" "the tap's checkout, build/tap/example-owner/homebrew-tap, has changes that are not committed" -- --publish "${REPOS[@]}"
rm -f "$tap_dir/notes.txt"
echo "a change" >>"$tap_dir/README.md"
publish_refused "a tap checkout with a change not committed" "has changes that are not committed" -- --publish "${REPOS[@]}"
tap_dir_git commit -q -am "a commit origin does not have"
publish_refused "a tap checkout that holds a commit origin does not have" "holds commits origin does not have (1)" -- --publish "${REPOS[@]}"
tap_dir_git reset -q --hard origin/main
tap_dir_git switch -q -c another
publish_refused "a tap checkout on another branch" "is on another, and the tap's default branch is main" -- --publish "${REPOS[@]}"
tap_dir_git switch -q main
tap_dir_git remote set-url origin https://github.com/example-owner/homebrew-other.git
publish_refused "a tap checkout of another repository" "is a clone of https://github.com/example-owner/homebrew-other.git, and the tap is example-owner/homebrew-tap" -- --publish "${REPOS[@]}"
rm -rf "$tree/build/tap"
cp "$state/gh/repos" "$fixture/repos"
# gh_repo <owner/name> <the rest of its line>: what the stand-in gh says of that repository.
gh_repo() { awk -F '\t' -v r="$1" -v rest="$2" '$1 == r { print r "\t" rest; next } { print }' "$fixture/repos" >"$state/gh/repos"; }
gh_repo example-owner/cc-for-mac-releases $'PRIVATE\tfalse\tfalse\tADMIN\tmain'
publish_refused "a releases repository that is private" "the releases repository, example-owner/cc-for-mac-releases, is private: Homebrew downloads the zip" -- --publish "${REPOS[@]}"
gh_repo example-owner/cc-for-mac-releases $'PUBLIC\tfalse\ttrue\tADMIN\t'
publish_refused "a releases repository with no commit" "the releases repository, example-owner/cc-for-mac-releases, has no commit yet" -- --publish "${REPOS[@]}"
gh_repo example-owner/cc-for-mac-releases $'PUBLIC\tfalse\tfalse\tREAD\tmain'
publish_refused "a releases repository gh's account may only read" "gh's account, example-owner, may only read example-owner/cc-for-mac-releases" -- --publish "${REPOS[@]}"
gh_repo example-owner/homebrew-tap $'PUBLIC\ttrue\tfalse\tADMIN\tmain'
publish_refused "an archived tap" "the tap, example-owner/homebrew-tap, is archived" -- --publish "${REPOS[@]}"
gh_repo example-owner/homebrew-tap $'PUBLIC\tfalse\tfalse\tNONE\tmain'
publish_refused "a tap gh's account has no access to" "gh's account, example-owner, has no access to example-owner/homebrew-tap" -- --publish "${REPOS[@]}"
cp "$fixture/repos" "$state/gh/repos"
publish_refused "a releases repository there is not" "there is no repository example-owner/nowhere on github.com that gh's account can see" \
  -- --publish --releases-repo example-owner/nowhere --tap example-owner/tap
publish_refused "a tap there is not" "there is no repository example-owner/homebrew-nowhere on github.com" \
  -- --publish --releases-repo example-owner/cc-for-mac-releases --tap example-owner/nowhere
cp "$home/.gitconfig" "$fixture/gitconfig"
printf '[user]\n\tuseConfigOnly = true\n[url "file://%s/github/"]\n\tinsteadOf = https://github.com/\n' "$state" >"$home/.gitconfig"
publish_refused "no name and email for git" "git has no name and email to commit the cask with" -- --publish "${REPOS[@]}"
cp "$fixture/gitconfig" "$home/.gitconfig"
publish_refused "a tap git may not push to" "git may not push to example-owner/homebrew-tap from this Mac" STANDIN_FAIL=push-access -- --publish "${REPOS[@]}"
check "  and it says how to let it" says "gh auth setup-git lets git push as gh's account"
echo "a note" >"$tree/notes.txt"
publish_refused "a checkout with a file git does not track" "the tree has changes that are not committed, or files git does not track" -- --publish "${REPOS[@]}"
rm -f "$tree/notes.txt"
printf 'x' >>"$rel/CC-for-Mac-0.1.0.zip"
publish_refused "a zip its SHA-256 does not match" "tools/release/cask.ts refused the release: " -- --publish "${REPOS[@]}"
check "  and says what does not match" says "does not match the 4e2a767076162dd15c1f9a97f3f961b771f947d006bc91c49d46e68d0f3e1a61 that CC-for-Mac-0.1.0.zip.sha256 names"
fresh
publish_refused "no release made" "build/release/0.1.0/ holds no CC-for-Mac-0.1.0.zip: a publish puts a release already made where the owner names" -- --publish "${REPOS[@]}"
check "  and nothing is written at all" nothing_written

echo "# What only the owner can supply: gh missing is blocked, exit 3"
if PATH=/usr/bin:/bin command -v gh >/dev/null 2>&1; then
  ok "gh missing # SKIP: a gh in /usr/bin or /bin would answer in its place, and the test never calls a real gh"
else
  fresh
  a_release
  rm -f "$bin/gh"
  release -- --publish "${REPOS[@]}"
  check "gh missing: exit 3, it says so, and nothing is published or written" \
    eval '[ "$status" = 3 ] && grep -E "^blocked: " "$out" | found -F -- "gh, GitHub'"'"'s command-line tool, is missing: brew install gh" && nothing_published && nothing_beside'
fi

echo "# A publish of the recorded release: the GitHub release with the zip and its SHA-256, then the cask in the tap"
fresh
a_release
before="$failures"
release "${ENV_SECRETS[@]}" -- --publish "${REPOS[@]}"
check "it exits 0" [ "$status" = 0 ]
publish_calls_in_order() {
  local at=0 pattern line
  for pattern in '^gh --version$' '^bun tools/release/cask\.ts build/release/0\.1\.0 --releases-repo example-owner/cc-for-mac-releases --check$' \
    '^gh auth status --hostname github\.com$' '^gh repo view example-owner/cc-for-mac-releases ' '^gh release view v0\.1\.0 --repo example-owner/cc-for-mac-releases ' \
    '^gh repo view example-owner/homebrew-tap ' '^gh repo clone example-owner/homebrew-tap build/tap/example-owner/homebrew-tap$' \
    '^git -C build/tap/example-owner/homebrew-tap status --porcelain$' '^git -C build/tap/example-owner/homebrew-tap fetch origin$' \
    '^git -C build/tap/example-owner/homebrew-tap push --dry-run origin HEAD:main$' \
    '^bun tools/release/cask\.ts build/release/0\.1\.0 --releases-repo example-owner/cc-for-mac-releases --out build/release/0\.1\.0/Casks/cc-for-mac\.rb$' \
    '^gh release create v0\.1\.0 build/release/0\.1\.0/CC-for-Mac-0\.1\.0\.zip build/release/0\.1\.0/CC-for-Mac-0\.1\.0\.zip\.sha256 --repo example-owner/cc-for-mac-releases --title CC for Mac 0\.1\.0 --notes ' \
    '^git -C build/tap/example-owner/homebrew-tap commit -q -m cc-for-mac 0\.1\.0$' '^git -C build/tap/example-owner/homebrew-tap push origin HEAD:main$'; do
    line="$(calls | sed -n "$((at + 1)),\$p" | grep -nE -m1 -- "$pattern" | cut -d: -f1)"
    if [ -z "$line" ]; then
      echo "# not called in order: $pattern"
      return 1
    fi
    at=$((at + line))
  done
}
check "the calls come in order: gh and the release checked, gh signed in, both repositories and the tap's checkout checked, then the cask, the GitHub release and the push" publish_calls_in_order
publishes_once() {
  [ "$(calls | grep -cE '^gh release create ')" = 1 ] && [ "$(calls | grep -cE '^git( -[Cc] [^ ]+)* push origin ')" = 1 ] &&
    not_called '^(curl|wget|scp|sftp|rsync|ssh|ftp|nc|aws|gsutil|rclone|az|s3cmd)( |$)' &&
    ! calls | grep -E '^gh ' | found -vE '^gh (--version|auth status --hostname github\.com|repo view |release view |repo clone |release create )'
}
check "it makes one GitHub release and one push, asks gh nothing else, and uploads nothing else" publishes_once
release_holds_both() {
  [ "$(cat "$the_release.assets")" = "$(printf '%s\n' "CC-for-Mac-0.1.0.zip $(sum_of "$rel/CC-for-Mac-0.1.0.zip")" \
    "CC-for-Mac-0.1.0.zip.sha256 $(sum_of "$rel/CC-for-Mac-0.1.0.zip.sha256")")" ] && [ "$(cat "$the_release")" = false ] &&
    [ ! -e "$the_release.target" ]
}
check "the GitHub release v0.1.0 holds the zip and its SHA-256 file, as the release folder holds them, is no draft, and is tagged on the default branch" release_holds_both
cask_as_written() {
  cmp -s "$rel/Casks/cc-for-mac.rb" "$repo/tools/release/fixtures/cask/cc-for-mac.rb" &&
    tap_git show main:Casks/cc-for-mac.rb | cmp -s - "$rel/Casks/cc-for-mac.rb"
}
check "the cask is the one tools/release/cask.ts writes for the recorded release, in the release's folder and on the tap's main" cask_as_written
tap_commit() {
  [ "$(tap_git rev-list --count main)" = 2 ] && [ "$(tap_git log -1 --format='%s|%an' main)" = "cc-for-mac 0.1.0|Example Owner" ] &&
    [ "$(tap_git diff --name-only main~1 main)" = "Casks/cc-for-mac.rb" ]
}
check "the tap's main gains one commit, cc-for-mac 0.1.0, by the owner's git identity, which changes the cask alone" tap_commit
publish_report_says() {
  has "$rel/publish.md" "# A publish of CC for Mac (CC-59)" &&
    has "$rel/publish.md" "- Version: 0.1.0, build 1, released from e93e8b1c1e4c0a60c0fe346f81c71ca1f55bd85d with no Mac check, as release.sh --no-mac-check made it, as its report.md says" &&
    has "$rel/publish.md" "- The GitHub release: v0.1.0 of github.com/example-owner/cc-for-mac-releases, with CC-for-Mac-0.1.0.zip and CC-for-Mac-0.1.0.zip.sha256: https://github.com/example-owner/cc-for-mac-releases/releases/tag/v0.1.0" &&
    has "$rel/publish.md" "- The tap: Casks/cc-for-mac.rb on main of github.com/example-owner/homebrew-tap, at $(tap_git rev-parse main)" &&
    has "$rel/publish.md" "- To install it: brew install --cask example-owner/tap/cc-for-mac" &&
    has "$rel/publish.md" '  sha256 "4e2a767076162dd15c1f9a97f3f961b771f947d006bc91c49d46e68d0f3e1a61"' &&
    grep -qE '^\| [0-9]+ \| `gh release create v0\.1\.0 .*` \| 0 \|$' "$rel/publish.md" && [ -s "$rel/publish.log" ]
}
check "publish.md names the release, the GitHub release, the tap's commit and how to install it, holds the cask, and every command with its exit status" publish_report_says
check "it says the release was made with --no-mac-check" says "The release was made with --no-mac-check: no run of tools/mac-check.sh vouches for its commit."
check "no secret shape it was given or shown, gh's token and git's address among them, reaches what it writes or prints" no_secrets
check "it prints the line to send back, last" last_line_is '^publish 0\.1\.0 \(build 1\) · [0-9a-f]{7} · github\.com/example-owner/cc-for-mac-releases · tap example-owner/tap · published: the GitHub release v0\.1\.0, and the cask in the tap · sha256 4e2a767076162dd15c1f9a97f3f961b771f947d006bc91c49d46e68d0f3e1a61 · exit 0$'
release_files_kept() {
  local file
  for file in CC-for-Mac-0.1.0.zip CC-for-Mac-0.1.0.zip.sha256 report.md; do
    cmp -s "$repo/tools/release/fixtures/release/0.1.0/$file" "$rel/$file" || return 1
  done
  [ "$(cd "$rel" && find . -mindepth 1 -maxdepth 1 | LC_ALL=C sort | tr '\n' ' ')" = "./CC-for-Mac-0.1.0.zip ./CC-for-Mac-0.1.0.zip.sha256 ./Casks ./publish.log ./publish.md ./report.md " ]
}
check "the release's own files are as they were, and beside them only the cask, publish.md and publish.log" release_files_kept
show_on_failure "$before"
release -- --publish "${REPOS[@]}"
check "publishing it again: exit 64, as a version is published once, and the tap is as it was" \
  eval '[ "$status" = 64 ] && says "already has a release v0.1.0: a version is published once" && [ "$(tap_git rev-list --count main)" = 2 ]'
rm -f "$the_release" "$the_release.assets"
: >"$state/calls.log"
release -- --publish "${REPOS[@]}"
check "a release deleted by hand and published again: exit 0, and the tap, which holds the cask already, gains no commit" \
  eval '[ "$status" = 0 ] && says "example-owner/homebrew-tap already holds this cask, as an earlier publish of 0.1.0 left it: there is nothing to commit." && [ "$(tap_git rev-list --count main)" = 2 ] && says "holds the files of an earlier publish, and there is no release v0.1.0: they go"'

fresh
a_release
fixture_git remote set-url origin https://github.com/Example-Owner/cc-for-mac-releases.git
release -- --publish "${REPOS[@]}"
check "a releases repository that is this clone's own origin: the tag marks the commit the release was made from" \
  eval '[ "$status" = 0 ] && [ "$(cat "$the_release.target" 2>/dev/null)" = e93e8b1c1e4c0a60c0fe346f81c71ca1f55bd85d ] && called "^gh release create v0\.1\.0 .* --repo example-owner/cc-for-mac-releases --target e93e8b1c1e4c0a60c0fe346f81c71ca1f55bd85d --title "'

echo "# Half published: a push or a release that fails says what was published and how to finish"
fresh
a_release
before="$failures"
release STANDIN_FAIL=push -- --publish "${REPOS[@]}"
check "a push that fails once the release is made: exit 1, and it says the release is published and the cask is not in the tap" \
  eval '[ "$status" = 1 ] && grep -E "^failed: " "$out" | found -F -- "the GitHub release v0.1.0 is published, and git could not push the cask to the tap"'
check "  the GitHub release exists, the tap is as it was, and the cask is committed in the tap's checkout" \
  eval '[ -f "$the_release" ] && [ "$(tap_git rev-list --count main)" = 1 ] && [ "$(tap_dir_git log -1 --format=%s)" = "cc-for-mac 0.1.0" ]'
check "  it says how to finish: the push, by hand" eval 'says "Half published: the GitHub release v0.1.0 is on github.com/example-owner/cc-for-mac-releases" && says "  git -C build/tap/example-owner/homebrew-tap push origin HEAD:main"'
check "  and publish.md says the same" eval 'has "$rel/publish.md" "- The tap: Casks/cc-for-mac.rb is committed in build/tap/example-owner/homebrew-tap, and not pushed" && has "$rel/publish.md" "Half published: "'
check "  the line to send back says where it failed, last" last_line_is ' · failed at 10\. Into the tap: Casks/cc-for-mac\.rb, committed, and pushed to main: the GitHub release v0\.1\.0 is published, and git could not push the cask to the tap \(exit 128\) · exit 1$'
(cd "$tree" && tap_dir_git push -q origin HEAD:main)
check "  and the push it names puts the cask in the tap" eval 'tap_git show main:Casks/cc-for-mac.rb | cmp -s - "$rel/Casks/cc-for-mac.rb"'
show_on_failure "$before"
fresh
a_release
before="$failures"
release STANDIN_FAIL=gh-release -- --publish "${REPOS[@]}"
check "a GitHub release that fails: exit 1, it says so, and nothing is in the tap" \
  eval '[ "$status" = 1 ] && grep -E "^failed: " "$out" | found -F -- "gh release create failed (exit 1), and nothing is in the tap" && [ "$(tap_git rev-list --count main)" = 1 ] && not_called "^git( -[Cc] [^ ]+)* push origin "'
check "  and publish.md says no release was made" has "$rel/publish.md" "- The GitHub release: none was made on github.com/example-owner/cc-for-mac-releases"
release -- --publish "${REPOS[@]}"
check "  then a publish that goes through: exit 0, in place of the earlier publish's files" \
  eval '[ "$status" = 0 ] && says "holds the files of an earlier publish" && [ "$(tap_git rev-list --count main)" = 2 ] && [ "$(grep -c "^# A publish of CC for Mac" "$rel/publish.md")" = 1 ]'
show_on_failure "$before"

# --- The checks bite ---

if [ -z "$PLANT" ]; then
  echo "# The checks bite: each catches a planted copy that breaks its rule"
  bites() {
    local kind="$1" rule="$2" label="$3"
    fresh
    if ! plant "$kind"; then
      not_ok "the plant $kind did not take"
      return
    fi
    release "${ENV_SECRETS[@]}" -- --no-mac-check
    if "$rule"; then
      not_ok "$label"
      echo "# the planted release ended with exit $status: $(grep -E '^(failed|refused|blocked): ' "$out" | tail -n 1)"
    else
      ok "$label"
    fi
  }
  bites deep never_deep "a copy that signs the app with --deep is caught"
  bites app-first core_before_app "a copy that signs the app before the core is caught"
  bites no-timestamp every_signing_hardened "a copy that drops --timestamp is caught"
  bites no-runtime every_signing_hardened "a copy that drops -o runtime is caught"
  bites strip never_strips "a copy that strips the core is caught"
  bites upload nothing_uploaded "a copy that uploads the zip is caught"
  bites secret no_secrets "a copy that logs what it was shown unredacted is caught"
  bites env no_secrets "a copy that logs its environment is caught"
  bites herdr-entitled herdr_core_bare "a copy that signs herdr-core with entitlements is caught"
  bites herdr-no-runtime every_signing_hardened "a copy that signs herdr-core without -o runtime is caught"
  bites herdr-after-app core_before_app "a copy that signs herdr-core after the app is caught"
  bites herdr-strip never_strips "a copy that strips herdr-core is caught"
  bites hook-bare hook_has_core_set "a copy that signs cc-hook without the core's set is caught"
  bites hook-no-timestamp every_signing_hardened "a copy that signs cc-hook without --timestamp is caught"
  bites hook-identifier cores_have_own_identifier "a copy that signs cc-hook under the core's identifier is caught"
  bites hook-strip never_strips "a copy that strips cc-hook is caught"
  # publish_bites <kind> <rule> <label> [VAR=value…]: a publish of the recorded release on a planted
  # copy of release.sh, which the rule must catch; with DIRTY_TAP=1, from a tap checkout that is dirty.
  publish_bites() {
    local kind="$1" rule="$2" label="$3"
    shift 3
    fresh
    a_release
    if ! plant "$kind"; then
      not_ok "the plant $kind did not take"
      return
    fi
    if [ "${DIRTY_TAP:-0}" = 1 ]; then tap_checkout && echo "a note" >"$tap_dir/notes.txt"; fi
    release "$@" -- --publish "${REPOS[@]}"
    if "$rule"; then
      not_ok "$label"
      echo "# the planted publish ended with exit $status: $(grep -E '^(failed|refused|blocked): ' "$out" | tail -n 1)"
    else
      ok "$label"
    fi
  }
  DIRTY_TAP=1 publish_bites publish-first nothing_published "a copy that makes the GitHub release before it checks the tap's checkout is caught"
  publish_bites publish-token no_secrets "a copy that shows gh's token unredacted is caught"
  publish_bites publish-unchecked-push nothing_published "a copy that goes on when git may not push to the tap is caught" STANDIN_FAIL=push-access
fi

echo
if [ "$failures" -gt 0 ]; then
  echo "# $failures check(s) failed"
  exit 1
fi
echo "# every check passed"
