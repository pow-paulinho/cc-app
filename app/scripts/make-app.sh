#!/usr/bin/env bash
# Builds "CC for Mac.app" from the Swift package and a compiled core, and signs it ad hoc.
#
#   app/scripts/make-app.sh <cc-core for darwin-arm64> [output directory]
#
# Beside the core it takes cc-hook, which `bun run build:darwin-arm64` compiles next to it
# (cc-hook-darwin-arm64 beside cc-core-darwin-arm64), and the herdr-core that
# tools/herdr-core/fetch.ts fetched into build/herdr-core/cache/, which it checks against
# CC-8's pins again before it takes it (CC-52).
#
# Apple silicon only. An ad hoc signature is no Developer ID: macOS will not open
# the app from a download until the owner allows it (see the README). To sign a copy
# with a Developer ID, notarize and staple it: app/scripts/sign-and-notarize.sh, on
# the owner's Mac (docs/proofs/signing.md).
set -euo pipefail

package="$(cd "$(dirname "$0")/.." && pwd)"
core="${1:?usage: make-app.sh <cc-core for darwin-arm64> [output directory]}"
out="${2:-$package/build}"
repository="$(cd "$package/.." && pwd)"

# cc-hook, compiled beside the core: the same name with cc-hook for cc-core (CC-52).
case "$(basename "$core")" in
  cc-core*) hook="$(dirname "$core")/cc-hook$(basename "$core" | sed 's/^cc-core//')" ;;
  *) echo "make-app.sh: the core's file is named cc-core..., and cc-hook... beside it: $core" >&2; exit 1 ;;
esac
[ -s "$hook" ] || { echo "make-app.sh: no cc-hook beside the core: $hook (bun run build:darwin-arm64 builds both)" >&2; exit 1; }

# herdr-core, as tools/herdr-core/fetch.ts left it, and only if it is still what the pins say.
pins="$repository/tools/herdr-proof/pins.json"
pin() { plutil -extract "$1" raw -o - "$pins"; }
herdr="$repository/build/herdr-core/cache/hc-$(pin version)-macos-aarch64"
for file in herdr-core:targets.macos-aarch64.executable_sha256 LICENSE:license_sha256 THIRD-PARTY-NOTICES:notices_sha256; do
  name="${file%%:*}"
  [ -s "$herdr/$name" ] || { echo "make-app.sh: $herdr/$name is missing: run bun tools/herdr-core/fetch.ts first" >&2; exit 1; }
  sum="$(shasum -a 256 "$herdr/$name" | cut -d' ' -f1)"
  [ "$sum" = "$(pin "${file#*:}")" ] || { echo "make-app.sh: $herdr/$name is not the pinned file (SHA-256 $sum)" >&2; exit 1; }
done

swift build --package-path "$package" -c release --arch arm64 --product CCForMac
bin="$(swift build --package-path "$package" -c release --arch arm64 --show-bin-path)"

mkdir -p "$out"
app="$(cd "$out" && pwd)/CC for Mac.app"
rm -rf "$app"
mkdir -p "$app/Contents/MacOS"
cp "$package/Info.plist" "$app/Contents/Info.plist"

# The version (CC-53), from one source: CFBundleShortVersionString is core/package.json's
# version, which the core answers hello with, and CFBundleVersion the count of commits at HEAD,
# which only grows as main does. In a shallow clone, or out of git, version.sh says so and
# writes 0, which no release has; app/scripts/release.sh refuses to release either.
"$package/scripts/version.sh" --write "$app/Contents/Info.plist"

cp "$bin/CCForMac" "$app/Contents/MacOS/CCForMac"
# Never strip or patch the core, or cc-hook: bun keeps the program inside the executable, in
# a section of its own (__BUN on macOS), and any rewrite of the binary voids its signature.
cp "$core" "$app/Contents/MacOS/cc-core"
cp "$hook" "$app/Contents/MacOS/cc-hook"
# The app's own herdr-core (CC-52), which the core starts as a core of its own.
cp "$herdr/herdr-core" "$app/Contents/MacOS/herdr-core"
chmod 755 "$app/Contents/MacOS/CCForMac" "$app/Contents/MacOS/cc-core" "$app/Contents/MacOS/cc-hook" \
  "$app/Contents/MacOS/herdr-core"

# The icons, rendered by tools/brand from the design system's own files: the menu bar
# mark, which the app loads from here, and the app icon, built with iconutil.
resources="$app/Contents/Resources"
mkdir -p "$resources"
cp "$package/Resources/MenuBarIcon.png" "$package/Resources/MenuBarIcon@2x.png" "$resources/"
iconutil --convert icns --output "$resources/AppIcon.icns" "$package/Resources/AppIcon.iconset"
# The onboarding's words, its one strings file: the bundled app reads this copy, never the
# resource bundle SwiftPM builds beside the binary, which is not in the app.
cp "$package/Sources/CCStudioModel/Resources/Onboarding.strings" "$resources/Onboarding.strings"
for file in AppIcon.icns MenuBarIcon.png MenuBarIcon@2x.png Onboarding.strings; do
  [ -s "$resources/$file" ] || { echo "make-app.sh: $file is missing from the bundle" >&2; exit 1; }
done

# The fonts the app registers at launch (CCFontRegistry): the four weights of Plus Jakarta
# Sans that tokens.json names, with their licence, from the vendored design system. Never
# a Bold or an ExtraBold. And the Hugeicons licence, for the icons CCTokens draws.
vendor="$repository/vendor/design-system/fonts"
fonts="$app/Contents/Resources/Fonts"
mkdir -p "$fonts" "$app/Contents/Resources/Licenses"
for file in PlusJakartaSans-Light.ttf PlusJakartaSans-Regular.ttf PlusJakartaSans-Medium.ttf \
  PlusJakartaSans-SemiBold.ttf OFL-PlusJakartaSans.txt; do
  cp "$vendor/$file" "$fonts/$file"
done
cp "$repository/vendor/hugeicons/LICENSE.md" "$app/Contents/Resources/Licenses/Hugeicons-LICENSE.md"
# herdr-core's licence and notices, as its release ships them, and its config, which turns its
# notes off: the core points herdr-core's XDG_CONFIG_HOME at Contents/Resources (CC-52).
cp "$herdr/LICENSE" "$app/Contents/Resources/Licenses/herdr-core-LICENSE"
cp "$herdr/THIRD-PARTY-NOTICES" "$app/Contents/Resources/Licenses/herdr-core-THIRD-PARTY-NOTICES"
mkdir -p "$resources/herdr-core"
cp "$package/Resources/herdr-core/config.toml" "$resources/herdr-core/config.toml"

# Inside out: herdr-core and cc-hook, then the core, then the app, whose signature seals
# theirs. herdr-core is signed again under the app's own identifier, which replaces Herdr's
# signature and keeps none of its entitlements: none is passed. Never --deep, which would
# sign them again under the app's identity.
codesign --force --sign - --identifier com.commitcycle.mac.herdr-core "$app/Contents/MacOS/herdr-core"
codesign --force --sign - --identifier com.commitcycle.mac.hook "$app/Contents/MacOS/cc-hook"
codesign --force --sign - --identifier com.commitcycle.mac.core "$app/Contents/MacOS/cc-core"
codesign --force --sign - "$app"
codesign --verify --strict --verbose=2 "$app"

echo "$app"
