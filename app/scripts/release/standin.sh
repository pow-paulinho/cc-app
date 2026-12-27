#!/usr/bin/env bash
# The stand-ins for the commands app/scripts/release.sh runs that app/scripts/signing/standin.sh
# does not stand in for, for the release's tests on Linux (CC-53): app/scripts/release/test.sh and
# tools/release/. app/scripts/release/fixture.sh links each name to this file, and it acts by the
# name it was called by. Each call is written to $STANDIN_STATE/calls.log, a line a call, as CC-3's
# stand-ins write theirs, so one log holds every call of a release in order.
#
# CC-3's stand-in keeps answering for codesign, spctl, security, otool, file, sw_vers, uname and
# xcodebuild, and for what xcrun and ditto do in sign-and-notarize.sh; this one hands those calls
# to it, through the links in .cc3/ beside it, and writes them down only once. To codesign it adds
# what CC-3's keeps no record of: a signature covers the bytes it signed, so a file changed after it
# was signed, by a strip or a patch, no longer verifies. To otool it adds that strip takes bun's
# __BUN segment out.
#
#   bun              --version answers STANDIN_BUN, 1.4.4 by default; install does nothing; run
#                    build:darwin-arm64 writes core/dist/cc-core-darwin-arm64, a stand-in core that
#                    answers hello with core/package.json's version, or STANDIN_CORE_VERSION, and
#                    dies as macOS kills it when its signature has the hardened runtime and lacks an
#                    entitlement $STANDIN_STATE/core-needs names; its SHA-256 goes in
#                    $STANDIN_STATE/core-built.sha256, and each start writes the names in its
#                    environment to $STANDIN_STATE/core-env.log. Beside it, cc-hook-darwin-arm64, a
#                    stand-in cc-hook that prints nothing and exits 0, and dies as the core does;
#                    its SHA-256 goes in $STANDIN_STATE/hook-built.sha256. tools/herdr-core/fetch.ts
#                    copies the herdr-core release fixture.sh made, $STANDIN_STATE/herdr-release/,
#                    into build/herdr-core/cache/hc-<the pins' version>-macos-aarch64/
#   swift            build writes the app's executable; --show-bin-path names where
#   xcrun            swift --version; every other call goes to CC-3's stand-in
#   xcode-select     -p names Xcode, unless STANDIN_NO_XCODE=1
#   iconutil         writes the icns it is asked for
#   plutil           -lint, -replace <key> -string <value>, and -extract <key path> raw [-o -] of a
#                    property list or a JSON file, with python3
#   ditto            -x -k <zip> <folder> unpacks what CC-3's stand-in zipped: the app it names, the
#                    signatures of herdr-core, cc-hook, the core and the app, and its stapled
#                    ticket; every other call goes to CC-3's stand-in
#   shasum           -a 256 <file>, and -a 256 -c <file>: a real SHA-256
#   strip, lipo, install_name_tool, codesign_allocate, bitcode_strip
#                    rewrite nothing: written down, and strip marks the file it was given, so a
#                    test sees the core changed
#   curl, wget, scp, sftp, rsync, ssh, ftp, nc, gh, aws, gsutil, rclone, az, s3cmd
#                    upload nothing and reach nothing: written down, and they answer 0, so only
#                    the test's check finds the upload
#   git              the real git (STANDIN_GIT, or the one $STANDIN_STATE/real-git names), written
#                    down; never push
#
# What a planted secret looks like on its way, as a real tool may print it: bun install and the
# build print an address, an app-specific password, a machine key, a token in a URL and a line
# naming a private key. The release must leave every one out of what it writes and prints.
#
#   STANDIN_FAIL=<name>    that step fails: bun-install, bun-build, hook-build (the core is built,
#                          and cc-hook is not), herdr-fetch, swift, iconutil, ditto-x, shasum,
#                          git-fetch
#   STANDIN_HANG=bun-build the core's build runs until a signal ends it
#   STANDIN_PYTHON         the python3 plutil parses property lists with
set -uo pipefail

name="$(basename "$0")"
here="$(dirname "$0")"
state="${STANDIN_STATE:?STANDIN_STATE names the folder the stand-ins keep their state in}"

fails() { [ "${STANDIN_FAIL:-}" = "$1" ]; }
key_of() { printf '%s' "$1" | sed 's|/|%|g'; }
python() { "${STANDIN_PYTHON:?STANDIN_PYTHON names the python3 plutil uses}" -I "$@"; }
sum_of() { python -c 'import hashlib, sys; print(hashlib.sha256(open(sys.argv[1], "rb").read()).hexdigest())' "$1"; }

# A call CC-3's stand-in answers: it writes the call down itself.
cc3() { exec "$here/.cc3/$name" "$@"; }
case "$name" in
  xcrun) [ "${1:-}" = swift ] || cc3 "$@" ;;
  ditto) [ "${1:-}" = -x ] || cc3 "$@" ;;
  otool)
    # strip marks its file (below), and takes bun's __BUN segment out of it.
    grep -q '^# stripped$' "${*: -1}" 2>/dev/null || cc3 "$@"
    ;;
  codesign)
    # What a signature covers: the SHA-256 of the file it signed, in $STANDIN_STATE/signed-sum/.
    path="${*: -1}"
    signed="$state/signed-sum/$(key_of "$path")"
    case " $* " in
      *" --verify "*)
        if [ -f "$path" ] && [ -f "$signed" ] && [ "$(sum_of "$path")" != "$(cat "$signed")" ]; then
          printf '%s\n' "$name $*" >>"$state/calls.log"
          echo "$path: invalid signature (code or signature have been modified)"
          exit 1
        fi
        ;;
      *" --sign "* | *" -s "*)
        "$here/.cc3/codesign" "$@"
        status=$?
        if [ "$status" = 0 ] && [ -f "$path" ]; then
          mkdir -p "$state/signed-sum"
          sum_of "$path" >"$signed"
        fi
        exit "$status"
        ;;
    esac
    cc3 "$@"
    ;;
esac

printf '%s\n' "$name $*" >>"$state/calls.log"

# What a real tool may print on its way, which no log of the release may keep.
planted_secrets() {
  echo "npm notice using the token for owner@example.com"
  echo "an app-specific password, as a tool may echo it: abcd-efgh-ijkl-mnop"
  echo "a machine key: ccm_live_9f8e7d6c5b4a3210zz"
  echo "GET https://owner:s3cr3tPassw0rd@registry.example.com/cc-core.tgz"
  echo "-----BEGIN PRIVATE KEY----- MIIEvQIBADANBgkqhkiG9w0BAQEFAASC"
}

# The stand-in core bun builds, which answers hello by each request's id with the version it was
# built with, and reads its own signature from CC-3's state, as CC-3's stand-in core does.
write_core() {
  local file="$1" version="$2"
  mkdir -p "$(dirname "$file")"
  {
    echo '#!/usr/bin/env bash'
    printf 'state=%q\nversion=%q\n' "$state" "$version"
    cat <<'EOF'
sig="$state/sig/$(printf '%s' "$0" | sed 's|/|%|g')"
# The names in its environment, less what bash sets for itself as it starts, which the real core,
# no bash script, never has.
env | cut -d= -f1 | grep -vxE 'PWD|OLDPWD|SHLVL|_' | LC_ALL=C sort | xargs >>"$state/core-env.log"
needs="$(cat "$state/core-needs" 2>/dev/null)"
if [ -f "$sig" ] && grep -q '^runtime=yes' "$sig"; then
  ents=" $(sed -n 's/^entitlements=//p' "$sig") "
  for need in $needs; do
    case "$ents" in *" $need "*) ;; *)
      echo "the stand-in core: killed, as macOS kills a signature it refuses" >&2
      kill -KILL $$
      ;;
    esac
  done
fi
exec awk -v version="$version" '{ id = $0; sub(/.*"id":/, "", id); sub(/[,}].*/, "", id); printf "{\"id\":%s,\"result\":{\"name\":\"cc-core\",\"version\":\"%s\",\"protocol\":1}}\n", id, version }'
EOF
  } >"$file"
  chmod 755 "$file"
}

# The stand-in cc-hook bun builds beside the core: like the real one it prints nothing and exits 0,
# whatever it is given, and it dies as the stand-in core does when macOS would kill it.
write_hook() {
  local file="$1"
  mkdir -p "$(dirname "$file")"
  {
    echo '#!/usr/bin/env bash'
    printf 'state=%q\n' "$state"
    cat <<'EOF'
sig="$state/sig/$(printf '%s' "$0" | sed 's|/|%|g')"
env | cut -d= -f1 | grep -vxE 'PWD|OLDPWD|SHLVL|_' | LC_ALL=C sort | xargs >>"$state/core-env.log"
needs="$(cat "$state/core-needs" 2>/dev/null)"
if [ -f "$sig" ] && grep -q '^runtime=yes' "$sig"; then
  ents=" $(sed -n 's/^entitlements=//p' "$sig") "
  for need in $needs; do
    case "$ents" in *" $need "*) ;; *) kill -KILL $$ ;; esac
  done
fi
cat >/dev/null
exit 0
EOF
  } >"$file"
  chmod 755 "$file"
}

case "$name" in
  bun)
    case "${1:-}" in
      --version) echo "${STANDIN_BUN:-1.4.4}" ;;
      install)
        planted_secrets
        if fails bun-install; then
          echo "error: lockfile had changes, but lockfile is frozen" >&2
          exit 1
        fi
        echo "Checked 12 installs across 14 packages (no changes)"
        ;;
      run)
        case "${2:-}" in
          build:darwin-arm64)
            planted_secrets
            if [ "${STANDIN_HANG:-}" = bun-build ]; then
              # Until a signal ends it, as a build the owner stops would: its pid in
              # $STANDIN_STATE/hanging, for the test to wait on.
              echo "$$" >"$state/hanging"
              exec sleep 600
            fi
            if fails bun-build; then
              echo "error: Could not resolve: \"./protocol/dispatch\"" >&2
              exit 1
            fi
            version="${STANDIN_CORE_VERSION:-$(sed -n 's/^[[:space:]]*"version"[[:space:]]*:[[:space:]]*"\([^"]*\)".*/\1/p' package.json | head -n 1)}"
            write_core dist/cc-core-darwin-arm64 "$version"
            # What it built, which the app must carry unchanged: never stripped, never patched.
            sum_of dist/cc-core-darwin-arm64 >"$state/core-built.sha256"
            echo "  [12ms]  compile  dist/cc-core-darwin-arm64"
            if fails hook-build; then
              echo "error: Could not resolve: \"./message.ts\"" >&2
              exit 1
            fi
            write_hook dist/cc-hook-darwin-arm64
            sum_of dist/cc-hook-darwin-arm64 >"$state/hook-built.sha256"
            echo "  [9ms]  compile  dist/cc-hook-darwin-arm64"
            ;;
          *) exit 1 ;;
        esac
        ;;
      tools/herdr-core/fetch.ts)
        # The herdr-core release fixture.sh made, which the checkout's pins name, into the cache
        # make-app.sh takes it from; it prints that folder last, as fetch.ts does.
        [ -f tools/herdr-core/fetch.ts ] || {
          echo "error: Module not found \"tools/herdr-core/fetch.ts\"" >&2
          exit 1
        }
        version="$(python -c 'import json, sys; print(json.load(open(sys.argv[1]))["version"])' tools/herdr-proof/pins.json)" || exit 1
        folder="$PWD/build/herdr-core/cache/hc-$version-macos-aarch64"
        if fails herdr-fetch; then
          rm -rf "$folder"
          echo "fetch.ts: refused: executable checksum: the download is not the pinned herdr-core" >&2
          exit 1
        fi
        mkdir -p "$folder"
        cp -p "$state/herdr-release/herdr-core" "$state/herdr-release/LICENSE" "$state/herdr-release/THIRD-PARTY-NOTICES" "$folder/"
        echo "archive checksum: as the pins say"
        echo "executable checksum: $(sum_of "$folder/herdr-core")"
        echo "version: hc $version"
        echo "$folder"
        ;;
      *) exit 1 ;;
    esac
    ;;
  swift)
    [ "${1:-}" = build ] || exit 1
    case " $* " in
      *" --show-bin-path "*) echo "$state/swift-bin" ;;
      *)
        if fails swift; then
          echo "error: compile command failed due to signal 9" >&2
          exit 1
        fi
        mkdir -p "$state/swift-bin"
        printf '%s\n' '#!/usr/bin/env bash' 'exit 0' >"$state/swift-bin/CCForMac"
        chmod 755 "$state/swift-bin/CCForMac"
        echo "Build of product 'CCForMac' complete! (1.20s)"
        ;;
    esac
    ;;
  xcrun)
    # xcrun swift --version
    [ "${2:-}" = --version ] || exit 1
    echo "swift-driver version: 1.127.14.1 Apple Swift version 6.2.1 (swiftlang-6.2.1.4.8 clang-1700.4.4.1)"
    echo "Target: arm64-apple-macosx26.0"
    ;;
  xcode-select)
    if [ "${STANDIN_NO_XCODE:-0}" = 1 ]; then
      echo "xcode-select: error: unable to get active developer directory, use \`sudo xcode-select --switch path/to/Xcode.app\` to set one (or see \`man xcode-select\`)" >&2
      exit 2
    fi
    echo /Applications/Xcode.app/Contents/Developer
    ;;
  iconutil)
    ! fails iconutil || exit 1
    # iconutil --convert icns --output <icns> <iconset>
    output=""
    while [ $# -gt 0 ]; do
      case "$1" in
        --output | -o)
          output="$2"
          shift
          ;;
      esac
      shift
    done
    [ -n "$output" ] && echo "an icns" >"$output"
    ;;
  plutil)
    case "${1:-}" in
      -lint)
        if python -c 'import plistlib, sys; plistlib.load(open(sys.argv[1], "rb"))' "$2" 2>/dev/null; then
          echo "$2: OK"
        else
          echo "$2: Encountered unknown tag"
          exit 1
        fi
        ;;
      -replace)
        [ "${3:-}" = -string ] || exit 1
        python -c '
import plistlib, sys
key, value, path = sys.argv[1], sys.argv[2], sys.argv[3]
with open(path, "rb") as f:
    plist = plistlib.load(f)
plist[key] = value
with open(path, "wb") as f:
    plistlib.dump(plist, f)
' "$2" "$4" "$5"
        ;;
      -extract)
        [ "${3:-}" = raw ] || exit 1
        key="$2"
        shift 3
        [ "${1:-}" != -o ] || shift 2
        python -c '
import json, plistlib, sys
key, path = sys.argv[1], sys.argv[2]
with open(path, "rb") as f:
    data = f.read()
try:
    value = plistlib.loads(data)
except Exception:
    value = json.loads(data)
for part in key.split("."):
    if isinstance(value, dict) and part in value:
        value = value[part]
    else:
        sys.stderr.write("%s: Could not extract value, error: No value at that key path or invalid key path: %s\n" % (path, key))
        sys.exit(1)
print(value)
' "$key" "${1:-}"
        ;;
      *) exit 1 ;;
    esac
    ;;
  ditto)
    # ditto -x -k <zip> <folder>: the app the zip names, with its signatures, what each signed, and
    # its stapled ticket, as the stand-ins keep them, each signature as old as it was.
    ! fails ditto-x || {
      echo "ditto: Couldn't read PKZip signature" >&2
      exit 1
    }
    zip="$3" folder="$4"
    app="$(sed -n 's/^a zip of //p' "$zip")"
    [ -d "$app" ] || {
      echo "ditto: $zip: not a zip of an app" >&2
      exit 1
    }
    mkdir -p "$folder" "$state/signed-sum"
    copy="$folder/$(basename "$app")"
    cp -R "$app" "$copy"
    for rel in Contents/MacOS/herdr-core Contents/MacOS/cc-hook Contents/MacOS/cc-core ""; do
      for kept in sig signed-sum; do
        from="$state/$kept/$(key_of "$app${rel:+/$rel}")"
        [ ! -f "$from" ] || cp -p "$from" "$state/$kept/$(key_of "$copy${rel:+/$rel}")"
      done
    done
    [ ! -f "$state/stapled-$(key_of "$app")" ] || cp -p "$state/stapled-$(key_of "$app")" "$state/stapled-$(key_of "$copy")"
    ;;
  shasum)
    ! fails shasum || exit 1
    # shasum -a 256 <file>, or shasum -a 256 -c <file of sums>
    [ "${1:-}" = -a ] && [ "${2:-}" = 256 ] || exit 1
    shift 2
    if command -v sha256sum >/dev/null 2>&1; then
      exec sha256sum "$@"
    fi
    exec "${STANDIN_PYTHON:?}" -I -c '
import hashlib, os, sys
args = sys.argv[1:]
def sum_of(path):
    with open(path, "rb") as f:
        return hashlib.sha256(f.read()).hexdigest()
if args[0] == "-c":
    ok = True
    for line in open(args[1]):
        digest, path = line.rstrip("\n").split("  ", 1)
        good = sum_of(path) == digest
        ok = ok and good
        print("%s: %s" % (path, "OK" if good else "FAILED"))
    sys.exit(0 if ok else 1)
for path in args:
    print("%s  %s" % (sum_of(path), path))
' "$@"
    ;;
  otool)
    # otool -l of a file strip marked: its load commands, and no __BUN segment among them.
    printf '%s\n' "Load command 3" "      cmd LC_SEGMENT_64" "  cmdsize 72" "  segname __LINKEDIT"
    ;;
  strip | lipo | install_name_tool | codesign_allocate | bitcode_strip)
    # Nothing is rewritten; strip leaves a mark on its file, as a strip changes a binary.
    if [ "$name" = strip ]; then
      file="${*: -1}"
      [ ! -f "$file" ] || echo "# stripped" >>"$file"
    fi
    ;;
  curl | wget | scp | sftp | rsync | ssh | ftp | nc | gh | aws | gsutil | rclone | az | s3cmd)
    # Nothing leaves: the test's own check finds the call.
    exit 0
    ;;
  git)
    case "${1:-}" in
      push)
        echo "the stand-in git: a release pushes nothing" >&2
        exit 1
        ;;
      fetch)
        if fails git-fetch; then
          echo "fatal: unable to access 'origin': Could not resolve host: github.com" >&2
          exit 128
        fi
        ;;
    esac
    real="${STANDIN_GIT:-$(cat "$state/real-git" 2>/dev/null)}"
    exec "${real:-/usr/bin/git}" "$@"
    ;;
  *)
    echo "standin.sh: no stand-in for $name" >&2
    exit 127
    ;;
esac
