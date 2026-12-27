#!/usr/bin/env bash
# A checkout to make a release from, on Linux, for the release's tests (CC-53):
# app/scripts/release/test.sh and tools/release/.
#
#   app/scripts/release/fixture.sh <an empty folder> [<the bash release.sh runs in>]
#
# It writes, in that folder:
#   origin.git/     a bare repository, which the checkout fetches main from
#   home/cc-app/    a clone of it at origin/main, with no change that is not committed: the files a
#                   release reads and runs, copied from this repository (release.sh,
#                   sign-and-notarize.sh, version.sh, make-app.sh, the entitlement sets and
#                   core.set, the Info.plist template, the icons and strings make-app.sh bundles,
#                   core/package.json, tools/mac-check.sh and .gitignore), and stand-ins for the
#                   fonts and the Hugeicons licence
#   bin/            a stand-in for every command a release runs that is not a plain POSIX tool:
#                   CC-3's app/scripts/signing/standin.sh and this folder's standin.sh; with a bash
#                   given, bash too, so every script a release runs runs in it
#   state/          what the stand-ins keep: calls.log, a call a line, and core-needs (allow-jit)
#
# Run a release in it as the tests do, with nothing of the caller's environment:
#   (cd home/cc-app && env -i PATH="$PWD/../../bin:/usr/bin:/bin" HOME="$PWD/.." \
#     STANDIN_STATE="$PWD/../../state" STANDIN_PYTHON="$(command -v python3)" \
#     bash app/scripts/release.sh --no-mac-check)
set -euo pipefail

here="$(cd "$(dirname "$0")" && pwd -P)"
repo="$(cd "$here/../../.." && pwd -P)"
folder="${1:?usage: app/scripts/release/fixture.sh <an empty folder> [<bash>]}"
script_bash="${2:-}"
mkdir -p "$folder"
folder="$(cd "$folder" && pwd -P)"
if [ -n "$(ls -A "$folder")" ]; then
  echo "fixture.sh: $folder is not empty" >&2
  exit 64
fi
real_git="$(command -v git)"
# The fixture's own git: none of this machine's configuration, which could sign, hook or rewrite.
git_q() {
  GIT_CONFIG_NOSYSTEM=1 GIT_CONFIG_GLOBAL=/dev/null HOME="$folder/home" \
    "$real_git" -c user.name=test -c user.email=test@example.com -c init.defaultBranch=main "$@"
}

tree="$folder/home/cc-app"
bin="$folder/bin"
state="$folder/state"
mkdir -p "$tree" "$bin/.cc3" "$state"

# The files a release reads and runs, as this repository holds them.
for file in app/scripts/release.sh app/scripts/sign-and-notarize.sh app/scripts/version.sh app/scripts/make-app.sh \
  app/Info.plist app/Resources/MenuBarIcon.png app/Resources/MenuBarIcon@2x.png \
  app/Sources/CCStudioModel/Resources/Onboarding.strings core/package.json tools/mac-check.sh .gitignore; do
  mkdir -p "$tree/$(dirname "$file")"
  cp -p "$repo/$file" "$tree/$file"
done
mkdir -p "$tree/app/entitlements" "$tree/app/Resources/AppIcon.iconset"
cp -p "$repo"/app/entitlements/*.plist "$repo/app/entitlements/core.set" "$tree/app/entitlements/"
cp -p "$repo"/app/Resources/AppIcon.iconset/* "$tree/app/Resources/AppIcon.iconset/"
# What make-app.sh only copies: a stand-in for each font and the licence, by its name.
mkdir -p "$tree/vendor/design-system/fonts" "$tree/vendor/hugeicons"
for file in OFL-PlusJakartaSans.txt PlusJakartaSans-Light.ttf PlusJakartaSans-Regular.ttf \
  PlusJakartaSans-Medium.ttf PlusJakartaSans-SemiBold.ttf; do
  echo "$file" >"$tree/vendor/design-system/fonts/$file"
done
echo "Hugeicons" >"$tree/vendor/hugeicons/LICENSE.md"

# origin, and the checkout at origin/main.
git_q init -q "$tree"
git_q -C "$tree" add -A
git_q -C "$tree" commit -q -m "the stand-in checkout"
git_q init -q --bare "$folder/origin.git"
git_q -C "$tree" remote add origin "$folder/origin.git"
git_q -C "$tree" push -q origin main
git_q -C "$tree" branch -q --set-upstream-to=origin/main main

# The stand-ins.
for name in codesign spctl security otool file sw_vers uname xcodebuild; do
  ln -s "$repo/app/scripts/signing/standin.sh" "$bin/$name"
done
for name in xcrun ditto; do ln -s "$repo/app/scripts/signing/standin.sh" "$bin/.cc3/$name"; done
for name in bun swift xcrun xcode-select iconutil plutil ditto shasum strip lipo install_name_tool \
  codesign_allocate bitcode_strip curl wget scp sftp rsync ssh ftp nc gh aws gsutil rclone az s3cmd git; do
  ln -s "$here/standin.sh" "$bin/$name"
done
if [ -n "$script_bash" ]; then ln -s "$(command -v "$script_bash")" "$bin/bash"; fi

echo allow-jit >"$state/core-needs"
echo "$real_git" >"$state/real-git"
: >"$state/calls.log"
