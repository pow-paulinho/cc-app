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
#                   core.set, the Info.plist template, the icons, strings and herdr-core config
#                   make-app.sh bundles, core/package.json, tools/herdr-core/fetch.ts,
#                   tools/release/cask.ts, tools/mac-check.sh and .gitignore); stand-ins for the
#                   fonts and the Hugeicons licence; and tools/herdr-proof/pins.json, this
#                   repository's pins with the checksums of the stand-in herdr-core release below
#                   in place of Herdr's
#   home/.gitconfig the name and address git commits with, and https://github.com/ sent to
#                   state/github/, so the tap a publish clones and pushes to is the fixture's own
#   bin/            a stand-in for every command a release runs that is not a plain POSIX tool:
#                   CC-3's app/scripts/signing/standin.sh and this folder's standin.sh; with a bash
#                   given, bash too, so every script a release runs runs in it
#   state/          what the stand-ins keep: calls.log, a call a line, core-needs (allow-jit), and
#                   herdr-release/, the herdr-core release the stand-in fetch.ts takes: a stand-in
#                   herdr-core that says it is hc <the pins' version>, its LICENSE and its
#                   THIRD-PARTY-NOTICES; for a publish (CC-59), real-bun, the bun that runs
#                   tools/release/cask.ts; gh/repos, the repositories the stand-in gh knows,
#                   example-owner/cc-for-mac-releases and example-owner/homebrew-tap, both public,
#                   open to its account and with main as their default branch; gh/releases/, the
#                   GitHub releases it made; and github/example-owner/homebrew-tap.git, the tap, a
#                   bare repository whose main holds a README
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
  app/Info.plist app/Resources/MenuBarIcon.png app/Resources/MenuBarIcon@2x.png app/Resources/herdr-core/config.toml \
  app/Sources/CCStudioModel/Resources/Onboarding.strings core/package.json tools/herdr-core/fetch.ts \
  tools/release/cask.ts tools/mac-check.sh .gitignore; do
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

# A herdr-core release of the fixture's own, and the pins that name it: this repository's pins, with
# its checksums in place of Herdr's, so make-app.sh's own check of the pins passes on it, and no
# other.
release="$state/herdr-release"
mkdir -p "$release" "$tree/tools/herdr-proof"
version="$(sed -n 's/^[[:space:]]*"version"[[:space:]]*:[[:space:]]*"\([^"]*\)".*/\1/p' "$repo/tools/herdr-proof/pins.json" | head -n 1)"
{
  echo '#!/usr/bin/env bash'
  printf 'version=%q\n' "$version"
  cat <<'EOF'
# The stand-in herdr-core: hc, answering as fetch.ts asks it.
case "${1:-}" in
  --version) echo "hc $version" ;;
  --licenses) echo "Third-party notices of the stand-in herdr-core" ;;
  *) exit 2 ;;
esac
EOF
} >"$release/herdr-core"
chmod 755 "$release/herdr-core"
echo "Apache License, Version 2.0, for the stand-in herdr-core" >"$release/LICENSE"
echo "Third-party notices of the stand-in herdr-core" >"$release/THIRD-PARTY-NOTICES"
python3 -I -c '
import hashlib, json, sys
pins, release, out = sys.argv[1], sys.argv[2], sys.argv[3]
def sum_of(name):
    with open(release + "/" + name, "rb") as f:
        return hashlib.sha256(f.read()).hexdigest()
data = json.load(open(pins))
data["comment"] = "The pins of the release test'"'"'s own stand-in herdr-core: this repository'"'"'s, with its checksums."
data["targets"]["macos-aarch64"]["executable_sha256"] = sum_of("herdr-core")
data["license_sha256"] = sum_of("LICENSE")
data["notices_sha256"] = sum_of("THIRD-PARTY-NOTICES")
with open(out, "w") as f:
    json.dump(data, f, indent=2)
    f.write("\n")
' "$repo/tools/herdr-proof/pins.json" "$release" "$tree/tools/herdr-proof/pins.json"

# origin, and the checkout at origin/main.
git_q init -q "$tree"
git_q -C "$tree" add -A
git_q -C "$tree" commit -q -m "the stand-in checkout"
git_q init -q --bare "$folder/origin.git"
git_q -C "$tree" remote add origin "$folder/origin.git"
git_q -C "$tree" push -q origin main
git_q -C "$tree" branch -q --set-upstream-to=origin/main main

# The stand-ins.
for name in spctl security file sw_vers uname xcodebuild; do
  ln -s "$repo/app/scripts/signing/standin.sh" "$bin/$name"
done
for name in xcrun ditto codesign otool; do ln -s "$repo/app/scripts/signing/standin.sh" "$bin/.cc3/$name"; done
for name in bun swift xcrun xcode-select iconutil plutil ditto shasum strip lipo install_name_tool codesign otool \
  codesign_allocate bitcode_strip curl wget scp sftp rsync ssh ftp nc gh aws gsutil rclone az s3cmd git; do
  ln -s "$here/standin.sh" "$bin/$name"
done
if [ -n "$script_bash" ]; then ln -s "$(command -v "$script_bash")" "$bin/bash"; fi

echo allow-jit >"$state/core-needs"
echo "$real_git" >"$state/real-git"
: >"$state/calls.log"

# For a publish (CC-59): the bun that runs tools/release/cask.ts, the repositories the stand-in gh
# knows, and the tap on github.com, as a bare repository of the fixture's own that git reaches
# through ~/.gitconfig. Its name and address are an owner's, which a publish leaves out of what it
# writes and prints.
# Run with no bun on PATH and no HOME, as tools/release/ runs it, the stand-in bun says it has none.
real_bun="$(command -v bun || true)"
echo "${real_bun:-${HOME:+$HOME/.bun/bin/bun}}" >"$state/real-bun"
mkdir -p "$state/gh/releases" "$state/github/example-owner"
printf '%s\t%s\t%s\t%s\t%s\t%s\n' \
  example-owner/cc-for-mac-releases PUBLIC false false ADMIN main \
  example-owner/homebrew-tap PUBLIC false false ADMIN main >"$state/gh/repos"
tap="$state/github/example-owner/homebrew-tap.git"
git_q init -q --bare "$tap"
git_q init -q "$state/tap-seed"
echo "# example-owner/homebrew-tap" >"$state/tap-seed/README.md"
git_q -C "$state/tap-seed" add README.md
git_q -C "$state/tap-seed" commit -q -m "a tap of the fixture's own"
git_q -C "$state/tap-seed" push -q "$tap" main
rm -rf "$state/tap-seed"
cat >"$folder/home/.gitconfig" <<EOF
[user]
	name = Example Owner
	email = owner@example.com
[url "file://$state/github/"]
	insteadOf = https://github.com/
EOF
