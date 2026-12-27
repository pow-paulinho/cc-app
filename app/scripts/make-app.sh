#!/usr/bin/env bash
# Builds "CC for Mac.app" from the Swift package and a compiled core, and signs it ad hoc.
#
#   app/scripts/make-app.sh <cc-core for darwin-arm64> [output directory]
#
# Apple silicon only. An ad hoc signature is no Developer ID: macOS will not open
# the app from a download until the owner allows it (see the README). To sign a copy
# with a Developer ID, notarize and staple it: app/scripts/sign-and-notarize.sh, on
# the owner's Mac (docs/proofs/signing.md).
set -euo pipefail

package="$(cd "$(dirname "$0")/.." && pwd)"
core="${1:?usage: make-app.sh <cc-core for darwin-arm64> [output directory]}"
out="${2:-$package/build}"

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
# Never strip or patch the core: bun keeps the program inside the executable, in a
# section of its own (__BUN on macOS), and any rewrite of the binary voids its signature.
cp "$core" "$app/Contents/MacOS/cc-core"
chmod 755 "$app/Contents/MacOS/CCForMac" "$app/Contents/MacOS/cc-core"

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
repository="$(cd "$package/.." && pwd)"
vendor="$repository/vendor/design-system/fonts"
fonts="$app/Contents/Resources/Fonts"
mkdir -p "$fonts" "$app/Contents/Resources/Licenses"
for file in PlusJakartaSans-Light.ttf PlusJakartaSans-Regular.ttf PlusJakartaSans-Medium.ttf \
  PlusJakartaSans-SemiBold.ttf OFL-PlusJakartaSans.txt; do
  cp "$vendor/$file" "$fonts/$file"
done
cp "$repository/vendor/hugeicons/LICENSE.md" "$app/Contents/Resources/Licenses/Hugeicons-LICENSE.md"

# Inside out: the core first, then the app, whose signature seals the core's.
# Never --deep, which would sign the core again under the app's identity.
codesign --force --sign - --identifier com.commitcycle.mac.core "$app/Contents/MacOS/cc-core"
codesign --force --sign - "$app"
codesign --verify --strict --verbose=2 "$app"

echo "$app"
