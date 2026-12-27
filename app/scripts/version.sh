#!/usr/bin/env bash
# The app's version, from one source (CC-53).
#
#   app/scripts/version.sh                    prints "<version> <build>", such as 0.1.0 484
#   app/scripts/version.sh --write <plist>    writes them into an Info.plist, with plutil, as
#                                             CFBundleShortVersionString and CFBundleVersion
#
# The version is core/package.json's, which the core also answers hello with, so the core's own
# version and the app's are one. CFBundleShortVersionString takes three numbers at most: the
# version must be <major>.<minor>.<patch>. The build is the count of commits at HEAD
# (git rev-list --count HEAD), which only grows as main does.
#
# In a shallow clone git counts only the commits it fetched, and out of a git checkout there is
# nothing to count: the build is then 0, a number no release has, and it says so on stderr.
# make-app.sh, which the Mac check runs too, goes on with it; app/scripts/release.sh refuses both.
#
# Exit codes: 0; 1 when core/package.json holds no such version or plutil could not write it;
# 64 on a usage error. It is written for macOS's own bash 3.2.
set -uo pipefail

ROOT="$(cd "$(dirname "$0")/../.." && pwd -P)"

say() { printf 'version.sh: %s\n' "$*" >&2; }

PLIST=""
case "${1:-}" in
  "") ;;
  --write)
    if [ $# -ne 2 ] || [ -z "$2" ]; then
      say "usage: app/scripts/version.sh [--write <Info.plist>]"
      exit 64
    fi
    PLIST="$2"
    ;;
  -h | --help)
    echo "usage: app/scripts/version.sh [--write <Info.plist>]"
    exit 0
    ;;
  *)
    say "usage: app/scripts/version.sh [--write <Info.plist>]"
    exit 64
    ;;
esac

# The version: the first "version" key of core/package.json, which is its own.
VERSION="$(sed -n 's/^[[:space:]]*"version"[[:space:]]*:[[:space:]]*"\([^"]*\)".*/\1/p' "$ROOT/core/package.json" 2>/dev/null | head -n 1)"
SHAPE='^(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)$'
if ! [[ $VERSION =~ $SHAPE ]]; then
  say "core/package.json's version is \"$VERSION\", and CFBundleShortVersionString takes three numbers, such as 0.1.0"
  exit 1
fi

# The build: the count of commits at HEAD, in this checkout and no other (a copy of the files
# inside another repository would count that one's).
BUILD=0 toplevel=""
if command -v git >/dev/null 2>&1; then
  toplevel="$(git -C "$ROOT" rev-parse --show-toplevel 2>/dev/null)" || toplevel=""
  if [ -n "$toplevel" ]; then toplevel="$(cd "$toplevel" && pwd -P)"; fi
fi
if ! command -v git >/dev/null 2>&1; then
  say "git is not on PATH, so there are no commits to count: CFBundleVersion is 0, which no release has"
elif [ "$toplevel" != "$ROOT" ]; then
  say "$ROOT is not a git checkout of its own, so there are no commits to count: CFBundleVersion is 0, which no release has"
elif [ "$(git -C "$ROOT" rev-parse --is-shallow-repository 2>/dev/null)" != false ]; then
  say "this is a shallow clone, and git counts only the commits it fetched: CFBundleVersion is 0, which no release has (git fetch --unshallow counts them all)"
else
  BUILD="$(git -C "$ROOT" rev-list --count HEAD 2>/dev/null)"
  case "$BUILD" in
    "" | *[!0-9]* | 0)
      say "git counted no commits at HEAD (\"$BUILD\"): CFBundleVersion is 0, which no release has"
      BUILD=0
      ;;
  esac
fi

if [ -z "$PLIST" ]; then
  printf '%s %s\n' "$VERSION" "$BUILD"
  exit 0
fi

if ! plutil -replace CFBundleShortVersionString -string "$VERSION" "$PLIST" ||
  ! plutil -replace CFBundleVersion -string "$BUILD" "$PLIST"; then
  say "plutil could not write the version into $PLIST"
  exit 1
fi
say "CFBundleShortVersionString $VERSION, CFBundleVersion $BUILD, in $PLIST"
