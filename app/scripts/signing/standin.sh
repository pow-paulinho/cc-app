#!/usr/bin/env bash
# One stand-in for every Mac command app/scripts/sign-and-notarize.sh runs, for its test on Linux
# (app/scripts/signing/test.sh): the test links each name to this file, and it acts by the name it
# was called by. Each call is written to $STANDIN_STATE/calls.log, a line a call.
#
# What a signature holds is kept in $STANDIN_STATE/sig/<the path, its slashes as %>: the identity,
# the identifier, whether it has the hardened runtime and a secure timestamp, its entitlements, and
# for an app whether its core, and cc-hook and herdr-core beside it (CC-52), were signed first. The
# test's stand-in core reads its own.
#
#   STANDIN_OS, STANDIN_ARCH      what uname -s and uname -m answer: Darwin and arm64 by default
#   STANDIN_IDENTITIES            what security find-identity lists: both (the default: an Apple
#                                 Development identity and a Developer ID Application one), none,
#                                 development (only the first), two (two Developer ID Application)
#   STANDIN_PROFILE               the one notarytool keychain profile saved: CC-for-Mac by default
#   STANDIN_NO_TOOL=<name>        xcrun cannot find that tool (notarytool or stapler)
#   STANDIN_NOTARY                Apple's answer: Accepted by default, Invalid, or refused (no id)
#   STANDIN_SPCTL=reject          spctl rejects the app
#   STANDIN_FAIL=<name>           that step fails: codesign-sign, codesign-verify (a signature the
#                                 stand-in made), codesign-verify-input (the app as built), ditto,
#                                 stapler
#   STANDIN_NO_BUN_SECTION=1      otool finds no __BUN section
#   STANDIN_PYTHON                the python3 plutil -lint parses property lists with
set -uo pipefail

name="$(basename "$0")"
state="${STANDIN_STATE:?STANDIN_STATE names the folder the stand-ins keep their state in}"
printf '%s\n' "$name $*" >>"$state/calls.log"

# The identities, as security find-identity -v -p codesigning lists them.
DEV_HASH=1111111111111111111111111111111111111111
DEVID_HASH=2222222222222222222222222222222222222222
OTHER_HASH=3333333333333333333333333333333333333333
DEV_NAME="Apple Development: owner@example.com (DEV0000000)"
DEVID_NAME="Developer ID Application: The Owner (TEAM000000)"
OTHER_NAME="Developer ID Application: Another Owner (TEAM111111)"

key_of() { printf '%s' "$1" | sed 's|/|%|g'; }
sig_of() { printf '%s/sig/%s' "$state" "$(key_of "$1")"; }
name_of() {
  case "$1" in
    "$DEVID_HASH" | "$DEVID_NAME") echo "$DEVID_NAME" ;;
    "$OTHER_HASH" | "$OTHER_NAME") echo "$OTHER_NAME" ;;
    "$DEV_HASH" | "$DEV_NAME") echo "$DEV_NAME" ;;
    -) echo "-" ;;
    *) echo "unknown" ;;
  esac
}
field() { sed -n "s/^$1=//p" "$2" 2>/dev/null; }

codesign_cmd() {
  local mode="" identity="" identifier="" runtime=no timestamp=no ents="none" show_ents=no path="" sig core_sig
  while [ $# -gt 0 ]; do
    case "$1" in
      --sign | -s)
        mode=sign identity="$2"
        shift
        ;;
      --identifier | -i)
        identifier="$2"
        shift
        ;;
      --timestamp) timestamp=yes ;;
      -o | --options)
        case "$2" in *runtime*) runtime=yes ;; esac
        shift
        ;;
      --entitlements)
        if [ "$2" = - ]; then
          show_ents=yes
        else
          ents="$(grep -o 'com\.apple\.security\.cs\.[a-z-]*' "$2" | sed 's/com\.apple\.security\.cs\.//' | xargs)"
          [ -n "$ents" ] || ents=none
        fi
        shift
        ;;
      --verify) mode=verify ;;
      --display | -d) mode=display ;;
      -*) ;;
      *) path="$1" ;;
    esac
    shift
  done
  sig="$(sig_of "$path")"
  case "$mode" in
    sign)
      if [ "${STANDIN_FAIL:-}" = codesign-sign ]; then
        echo "$path: The timestamp service is not available."
        return 1
      fi
      [ -e "$path" ] || {
        echo "$path: No such file or directory"
        return 1
      }
      mkdir -p "$state/sig"
      if [ -d "$path" ]; then
        identifier="${identifier:-com.commitcycle.mac}"
        # The core, and each executable beside it that the bundle holds, signed first, by the same identity.
        core_first=yes
        for nested in cc-core cc-hook herdr-core; do
          [ "$nested" = cc-core ] || [ -e "$path/Contents/MacOS/$nested" ] || continue
          core_sig="$(sig_of "$path/Contents/MacOS/$nested")"
          if [ ! -f "$core_sig" ] || [ "$(field identity "$core_sig")" != "$identity" ]; then core_first=no; fi
        done
      else
        identifier="${identifier:-$(basename "$path")}"
        core_first=-
      fi
      printf '%s\n' "identity=$identity" "identifier=$identifier" "runtime=$runtime" "timestamp=$timestamp" \
        "entitlements=$ents" "core_first=$core_first" >"$sig"
      echo "$path: replacing existing signature"
      ;;
    verify)
      if { [ "${STANDIN_FAIL:-}" = codesign-verify ] && [ -f "$sig" ]; } ||
        { [ "${STANDIN_FAIL:-}" = codesign-verify-input ] && [ ! -f "$sig" ]; }; then
        echo "$path: invalid signature (code or signature have been modified)"
        return 1
      fi
      if [ -d "$path" ] && [ -f "$sig" ]; then
        for nested in cc-core cc-hook herdr-core; do
          core_sig="$(sig_of "$path/Contents/MacOS/$nested")"
          if [ "$(field core_first "$sig")" != yes ] || [ "$core_sig" -nt "$sig" ]; then
            echo "$path: a sealed resource is missing or invalid"
            echo "In subcomponent: $path/Contents/MacOS/$nested"
            return 1
          fi
        done
      fi
      echo "$path: valid on disk"
      echo "$path: satisfies its Designated Requirement"
      ;;
    display)
      echo "Executable=$path"
      if [ ! -f "$sig" ]; then
        echo "Identifier=$(if [ -d "$path" ]; then echo com.commitcycle.mac; else echo com.commitcycle.mac.core; fi)"
        echo "CodeDirectory v=20400 size=1234 flags=0x2(adhoc) hashes=30+2 location=embedded"
        echo "Signature=adhoc"
        return 0
      fi
      echo "Identifier=$(field identifier "$sig")"
      if [ "$(field runtime "$sig")" = yes ]; then
        echo "CodeDirectory v=20500 size=1234 flags=0x10000(runtime) hashes=30+7 location=embedded"
      else
        echo "CodeDirectory v=20500 size=1234 flags=0x0(none) hashes=30+7 location=embedded"
      fi
      echo "Authority=$(name_of "$(field identity "$sig")")"
      echo "Authority=Developer ID Certification Authority"
      echo "Authority=Apple Root CA"
      if [ "$(field timestamp "$sig")" = yes ]; then echo "Timestamp=25 Dec 2026 at 10:00:00"; fi
      echo "TeamIdentifier=TEAM000000"
      echo "CDHash=c0ffee00c0ffee00c0ffee00c0ffee00c0ffee00"
      if [ "$show_ents" = yes ] && [ "$(field entitlements "$sig")" != none ]; then
        echo "[Dict]"
        for key in $(field entitlements "$sig"); do
          printf '\t[Key] com.apple.security.cs.%s\n\t[Value]\n\t\t[Bool] true\n' "$key"
        done
      fi
      ;;
  esac
}

case "$name" in
  uname)
    case "${1:-}" in
      -s) echo "${STANDIN_OS:-Darwin}" ;;
      -m) echo "${STANDIN_ARCH:-arm64}" ;;
      *) exec /bin/uname "$@" ;;
    esac
    ;;
  sw_vers)
    case "${1:-}" in
      -productVersion) echo 27.1 ;;
      -buildVersion) echo 27B55 ;;
    esac
    ;;
  xcodebuild) printf '%s\n' "Xcode 27.3" "Build version 27C47" ;;
  file) echo "$1: Mach-O 64-bit executable arm64" ;;
  otool)
    [ "${STANDIN_NO_BUN_SECTION:-0}" = 1 ] && exit 0
    printf '%s\n' "Load command 4" "      cmd LC_SEGMENT_64" "  cmdsize 152" "  segname __BUN" "   vmaddr 0x0000000104000000"
    ;;
  plutil)
    [ "${1:-}" = -lint ] || exit 1
    if "${STANDIN_PYTHON:?}" -I -c 'import plistlib, sys; plistlib.load(open(sys.argv[1], "rb"))' "$2" 2>/dev/null; then
      echo "$2: OK"
    else
      echo "$2: Encountered unknown tag"
      exit 1
    fi
    ;;
  security)
    case "${1:-}" in
      find-identity)
        case "${STANDIN_IDENTITIES:-both}" in
          none) echo "     0 valid identities found" ;;
          development) printf '%s\n' "  1) $DEV_HASH \"$DEV_NAME\"" "     1 valid identities found" ;;
          two) printf '%s\n' "  1) $DEVID_HASH \"$DEVID_NAME\"" "  2) $OTHER_HASH \"$OTHER_NAME\"" "     2 valid identities found" ;;
          *) printf '%s\n' "  1) $DEV_HASH \"$DEV_NAME\"" "  2) $DEVID_HASH \"$DEVID_NAME\"" "     2 valid identities found" ;;
        esac
        ;;
      *) exit 1 ;;
    esac
    ;;
  codesign) codesign_cmd "$@" ;;
  ditto)
    [ "${STANDIN_FAIL:-}" != ditto ] || {
      echo "ditto: Cannot get the real path for source"
      exit 1
    }
    if [ "${1:-}" = -c ]; then
      # ditto -c -k --keepParent <app> <zip>: the zip names the app it holds.
      [ -d "$4" ] || exit 1
      printf 'a zip of %s\n' "$4" >"$5"
    else
      cp -R "$1" "$2"
    fi
    ;;
  shasum) echo "0000000000000000000000000000000000000000000000000000000000000000  ${3:-}" ;;
  spctl)
    app="${*: -1}"
    if [ "${STANDIN_SPCTL:-}" = reject ] || [ ! -f "$state/stapled-$(key_of "$app")" ]; then
      printf '%s\n' "$app: rejected" "source=Unnotarized Developer ID" >&2
      exit 3
    fi
    printf '%s\n' "$app: accepted" "source=Notarized Developer ID" "origin=$DEVID_NAME" >&2
    ;;
  xcrun)
    tool="${1:-}"
    shift
    case "$tool" in
      --find)
        if [ "${STANDIN_NO_TOOL:-}" = "$1" ]; then
          echo "xcrun: error: unable to find utility \"$1\", not a developer tool or in PATH" >&2
          exit 1
        fi
        echo "/Applications/Xcode.app/Contents/Developer/usr/bin/$1"
        ;;
      notarytool)
        verb="${1:-}"
        shift
        profile=""
        args=("$@")
        for ((i = 0; i < ${#args[@]}; i++)); do
          if [ "${args[$i]}" = --keychain-profile ]; then profile="${args[$((i + 1))]}"; fi
        done
        case "$verb" in
          --version) echo "1.1.0 (40)" ;;
          history)
            if [ "$profile" != "${STANDIN_PROFILE:-CC-for-Mac}" ]; then
              echo "Error: No Keychain password item found for profile: $profile" >&2
              exit 1
            fi
            # A listing the script never keeps: another product of the team's, and an address.
            printf '%s\n' "Successfully received submission history." "  name: Another-Product.zip" "  createdDate: 2026-12-01 by owner@example.com"
            ;;
          submit)
            zip="$1"
            # What a real notarytool may say on its way: shapes the log must leave out.
            echo "Conducting pre-submission checks for $(basename "$zip"): owner@example.com, abcd-efgh-ijkl-mnop" >&2
            app="$(sed -n 's/^a zip of //p' "$zip")"
            core_sig="$(sig_of "$app/Contents/MacOS/cc-core")"
            answer="${STANDIN_NOTARY:-Accepted}"
            # As Apple does: no hardened runtime or no secure timestamp on any executable is invalid.
            for sig in "$(sig_of "$app")" "$core_sig" "$(sig_of "$app/Contents/MacOS/cc-hook")" \
              "$(sig_of "$app/Contents/MacOS/herdr-core")"; do
              if [ "$(field runtime "$sig")" != yes ] || [ "$(field timestamp "$sig")" != yes ]; then answer=Invalid; fi
            done
            if [ "$answer" = refused ]; then
              echo "Error: HTTP status code: 401. Unable to authenticate." >&2
              exit 1
            fi
            echo "$answer" >"$state/notary-answer"
            echo "$app" >"$state/notary-app"
            printf '{"id":"5e1f0c2a-0000-4000-8000-00000000cc03","message":"Processing complete","status":"%s"}\n' "$answer"
            [ "$answer" = Accepted ] || exit 1
            ;;
          log)
            out="${args[$((${#args[@]} - 1))]}"
            issues=null
            if [ "$(cat "$state/notary-answer" 2>/dev/null)" != Accepted ]; then
              issues='[{"severity":"error","path":"CC-for-Mac-notary.zip/CC for Mac.app/Contents/MacOS/cc-core","message":"The executable does not have the hardened runtime enabled."}]'
            fi
            printf '{"jobId":"%s","status":"%s","issues":%s,"ticketContents":[{"path":"CC-for-Mac-notary.zip/CC for Mac.app/Contents/MacOS/cc-core","cdhash":"c0ffee00"}]}\n' \
              "$1" "$(cat "$state/notary-answer" 2>/dev/null)" "$issues" >"$out"
            echo "Successfully downloaded submission log"
            ;;
          *) exit 1 ;;
        esac
        ;;
      stapler)
        verb="${1:-}"
        app="${2:-}"
        if [ "${STANDIN_FAIL:-}" = stapler ]; then
          echo "Could not validate ticket for $app" >&2
          exit 65
        fi
        case "$verb" in
          staple)
            if [ "$(cat "$state/notary-answer" 2>/dev/null)" != Accepted ] || [ "$(cat "$state/notary-app")" != "$app" ]; then
              echo "CloudKit query for $app failed: Record not found" >&2
              exit 65
            fi
            : >"$state/stapled-$(key_of "$app")"
            echo "The staple and validate action worked!"
            ;;
          validate)
            [ -f "$state/stapled-$(key_of "$app")" ] || {
              echo "$app does not have a ticket stapled to it." >&2
              exit 65
            }
            echo "The validate action worked!"
            ;;
        esac
        ;;
      *) exit 1 ;;
    esac
    ;;
  *)
    echo "standin.sh: no stand-in for $name" >&2
    exit 127
    ;;
esac
