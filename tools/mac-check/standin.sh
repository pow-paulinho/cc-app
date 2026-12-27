#!/usr/bin/env bash
# One stand-in for every Mac command and every script tools/mac-check.sh calls, for its test on
# Linux (tools/mac-check/test.sh): the test links each name to this file, and it acts by the name
# it was called by. Each call is written to $STANDIN_STATE/calls.log. The defaults it keeps are
# files under $STANDIN_STATE/defaults/<domain>/<key>, holding a type and a value.
#
#   STANDIN_FAIL=<name>        that command or script prints a few lines and fails
#   STANDIN_HANG=<name>        it writes $STANDIN_STATE/hanging-<name> and its pid, and waits
#   STANDIN_ACCESSIBILITY, STANDIN_SCREEN, STANDIN_AUTOMATION
#                              yes (the default) or no: what macOS lets the terminal do
#   STANDIN_PAIRED=1           the Keychain holds a key of CC for Mac's
#   STANDIN_CAPTURE_REFUSED=1  capture.sh says macOS refused it, as it does, and exits 0
#   STANDIN_LEAVE_KEYCHAIN=1   check-no-keys.test.sh adds its keychain to the search list, and dies
#   STANDIN_ADD_KEYCHAIN=1     check-no-keys.test.sh adds another keychain, which is not the run's
#   STANDIN_KEYCHAINS_FAIL=1   security cannot list the keychains
#   STANDIN_RUNNING=here|elsewhere
#                              CC for Mac runs in this Mac user, or in another
#   STANDIN_OWNER_OPENS_APP=1  the owner opens CC for Mac while smoke.sh runs
#   STANDIN_OWNER_WRITES_DEFAULTS=1
#                              the owner's CC for Mac writes its defaults while the catalog is drawn
#   STANDIN_STANDARD_USER=1    this Mac user is not an Administrator
#   STANDIN_ARCH=<machine>     what uname -m answers; arm64 by default
#   STANDIN_XCODE=<version>    the Xcode xcodebuild -version names; 26.1 (17B55) by default
#   STANDIN_SWIFT=<version>    the Swift swift --version names; 6.2.1 by default
#
# The names a swift call answers to for STANDIN_FAIL and STANDIN_HANG: swift-test, the tests
# before the UI tests, and swift-ui-tests.
set -uo pipefail

name="$(basename "$0")"
state="${STANDIN_STATE:?STANDIN_STATE names the folder the stand-ins keep their state in}"
printf '%s\n' "$name $*" >>"$state/calls.log"

fail_if() {
  if [ "${STANDIN_FAIL:-}" = "$1" ]; then
    echo "$1: the stand-in fails, as asked, in $PWD"
    echo "$1: a key's shape, which the report leaves out: ccm_0123456789abcdef0123456789abcdef"
    exit 1
  fi
}
hang_if() {
  if [ "${STANDIN_HANG:-}" = "$1" ]; then
    echo "$$" >"$state/hanging-$1"
    while :; do sleep 1; done
  fi
}

# The defaults store.
domain_dir() {
  case "$1" in
    -g | NSGlobalDomain) echo "$state/defaults/NSGlobalDomain" ;;
    *) echo "$state/defaults/$1" ;;
  esac
}
defaults_cmd() {
  local verb="$1" dir key type value
  shift
  dir="$(domain_dir "$1")"
  key="${2:-}"
  case "$verb" in
    read)
      if [ -z "$key" ]; then
        [ -d "$dir" ] || {
          echo "Domain $1 does not exist" >&2
          return 1
        }
        echo "{"
        for file in "$dir"/*; do
          [ -f "$file" ] && echo "    $(basename "$file") = $(sed -n 2p "$file");"
        done
        echo "}"
        return 0
      fi
      [ -f "$dir/$key" ] || {
        echo "The domain/default pair of ($1, $key) does not exist" >&2
        return 1
      }
      sed -n 2p "$dir/$key"
      ;;
    read-type)
      [ -f "$dir/$key" ] || return 1
      echo "Type is $(sed -n 1p "$dir/$key")"
      ;;
    write)
      case "${3:-}" in
        -int | -integer) type=integer value="$4" ;;
        -float) type=float value="$4" ;;
        -bool | -boolean)
          type=boolean
          case "$4" in true | yes | YES | 1) value=1 ;; *) value=0 ;; esac
          ;;
        -string) type=string value="$4" ;;
        *) type=string value="$3" ;;
      esac
      mkdir -p "$dir"
      printf '%s\n%s\n' "$type" "$value" >"$dir/$key"
      ;;
    delete)
      if [ -z "$key" ]; then
        [ -d "$dir" ] || return 1
        rm -rf "$dir"
      else
        [ -f "$dir/$key" ] || return 1
        rm -f "$dir/$key"
      fi
      ;;
    *) return 1 ;;
  esac
}
keyboard() { defaults_cmd read -g AppleKeyboardUIMode 2>/dev/null || echo "not set"; }
keyboard_is_off() { case "$(keyboard)" in "not set" | 0) return 0 ;; esac; return 1; }

case "$name" in
  defaults) defaults_cmd "$@" ;;
  osascript)
    script="${2:-}"
    case "$script" in
      *"get dark mode"*)
        if [ "${STANDIN_AUTOMATION:-yes}" = no ]; then
          echo "execution error: Not authorized to send Apple events to System Events. (-1743)" >&2
          exit 1
        fi
        if defaults_cmd read -g AppleInterfaceStyle >/dev/null 2>&1; then echo true; else echo false; fi
        ;;
      *"set dark mode to true"*)
        [ "${STANDIN_AUTOMATION:-yes}" = yes ] || exit 1
        defaults_cmd write -g AppleInterfaceStyle -string Dark
        # As choosing Light or Dark does: Auto is off after it.
        if defaults_cmd read -g AppleInterfaceStyleSwitchesAutomatically >/dev/null 2>&1; then
          defaults_cmd write -g AppleInterfaceStyleSwitchesAutomatically -bool false
        fi
        ;;
      *"set dark mode to false"*)
        [ "${STANDIN_AUTOMATION:-yes}" = yes ] || exit 1
        defaults_cmd delete -g AppleInterfaceStyle 2>/dev/null || true
        if defaults_cmd read -g AppleInterfaceStyleSwitchesAutomatically >/dev/null 2>&1; then
          defaults_cmd write -g AppleInterfaceStyleSwitchesAutomatically -bool false
        fi
        ;;
    esac
    ;;
  swiftc)
    out=""
    while [ $# -gt 0 ]; do
      if [ "$1" = -o ]; then out="$2" && shift; fi
      shift
    done
    # The permissions check, which answers what the stand-in's variables say when it runs.
    cat >"$out" <<'EOF'
#!/usr/bin/env bash
echo "accessibility ${STANDIN_ACCESSIBILITY:-yes}"
echo "screen-recording ${STANDIN_SCREEN:-yes}"
EOF
    chmod +x "$out"
    ;;
  swift)
    case "$*" in
      --version) printf '%s\n' "Apple Swift version ${STANDIN_SWIFT:-6.2.1} (swiftlang-6.2.1.4.8 clang-1700.4.4.1)" "Target: arm64-apple-macosx26.0" ;;
      *--show-bin-path*) echo "$PWD/app/.build/debug" ;;
      *"--product RenderScreens"*)
        mkdir -p "$PWD/app/.build/debug"
        ln -sf "$0" "$PWD/app/.build/debug/RenderScreens"
        echo "A poll token's shape, which the logs leave out: pair_Zx9-Qw8_Lm7Kp6"
        echo "Build of product 'RenderScreens' complete!"
        ;;
      *"--skip CCForMacUITests"*)
        fail_if swift-test
        hang_if swift-test
        [ "${CC_STUB_BOARD_BIN:-}" = "$PWD/core/dist/stub-board-darwin-arm64" ] || {
          echo "CC_STUB_BOARD_BIN is ${CC_STUB_BOARD_BIN:-not set}"
          exit 1
        }
        keyboard_is_off || {
          echo "keyboard navigation is $(keyboard) for the tests before CI turns it on"
          exit 1
        }
        printf '%s\n' "◇ Test run started." "✔ Test run with 12 tests in 3 suites passed after 0.100 seconds."
        ;;
      *"--filter CCForMacUITests"*)
        fail_if swift-ui-tests
        hang_if swift-ui-tests
        if [ "${CC_FULL_KEYBOARD_ACCESS:-}" != 1 ] || [ "$(keyboard)" != 2 ]; then
          echo "keyboard navigation is $(keyboard), and CC_FULL_KEYBOARD_ACCESS is ${CC_FULL_KEYBOARD_ACCESS:-not set}"
          exit 1
        fi
        printf '%s\n' "◇ Test run started." "✔ Test run with 36 tests in 8 suites passed after 9.000 seconds."
        ;;
      *) exit 1 ;;
    esac
    ;;
  RenderScreens)
    case "${1:-}" in
      --fonts)
        echo "RenderScreens: PlusJakartaSans-Light does not resolve after registering the fonts in $2" >&2
        exit 1
        ;;
      --focus)
        fail_if render-focus
        [ "$(keyboard)" = 2 ] || {
          echo "keyboard navigation is $(keyboard) for the focus pictures"
          exit 1
        }
        mkdir -p "$2"
        : >"$2/studio-default-light-focus-0.png"
        ;;
      *)
        fail_if render-catalog
        # The owner's own CC for Mac, which writes its defaults while the check runs.
        if [ "${STANDIN_OWNER_WRITES_DEFAULTS:-0}" = 1 ]; then
          defaults_cmd write com.commitcycle.mac onboardingFinished -bool true
        fi
        keyboard_is_off || {
          echo "keyboard navigation is $(keyboard) for the catalog's pictures"
          exit 1
        }
        mkdir -p "$1"
        echo '{"files":[]}' >"$1/index.json"
        : >"$1/specimen-default-light-minimum.png"
        ;;
    esac
    ;;
  xcodebuild)
    case "${STANDIN_XCODE:-26.1}" in
      26.1) printf '%s\n' "Xcode 26.1" "Build version 17B55" ;;
      27.3) printf '%s\n' "Xcode 27.3" "Build version 27C47" ;;
      *) printf '%s\n' "Xcode $STANDIN_XCODE" "Build version 99A1" ;;
    esac
    ;;
  xcode-select) echo "/Applications/Xcode.app/Contents/Developer" ;;
  sw_vers)
    case "${1:-}" in
      -productVersion) echo 26.1 ;;
      -buildVersion) echo 25B78 ;;
      *) printf '%s\n' "ProductName:		macOS" "ProductVersion:		26.1" "BuildVersion:		25B78" ;;
    esac
    ;;
  uname)
    if [ "${1:-}" = -m ]; then echo "${STANDIN_ARCH:-arm64}"; else exec /bin/uname "$@"; fi
    ;;
  id)
    if [ "${1:-}" = -Gn ]; then
      if [ "${STANDIN_STANDARD_USER:-0}" = 1 ]; then echo "staff everyone"; else echo "staff everyone admin"; fi
      exit 0
    fi
    for real in /usr/bin/id /bin/id; do
      if [ -x "$real" ]; then exec "$real" "$@"; fi
    done
    exit 1
    ;;
  caffeinate)
    # caffeinate -dimsu -w <pid>: awake until that process ends.
    echo "$$" >"$state/caffeinate"
    while [ $# -gt 0 ] && [ "$1" != -w ]; do shift; done
    while kill -0 "${2:-0}" 2>/dev/null; do sleep 0.2; done
    ;;
  bun)
    fail_if bun
    case "$*" in
      --version) echo 1.4.4 ;;
      "install --frozen-lockfile") echo "Checked 5 installs across 6 packages (no changes)" ;;
      "run build:darwin-arm64")
        mkdir -p dist
        cat >dist/cc-core-darwin-arm64 <<'EOF'
#!/usr/bin/env bash
# A stand-in core: one answer to each request, by its id.
while IFS= read -r line; do
  id="${line#*\"id\":}"
  id="${id%%,*}"
  printf '{"id":%s,"result":{"name":"cc-core","version":"0.1.0","protocol":1}}\n' "$id"
done
EOF
        chmod +x dist/cc-core-darwin-arm64
        # cc-hook, which the same build compiles beside the core (CC-52).
        printf '%s\n' '#!/usr/bin/env bash' 'exit 0' >dist/cc-hook-darwin-arm64
        chmod +x dist/cc-hook-darwin-arm64
        ;;
      "tools/herdr-core/fetch.ts")
        # herdr-core's fetch (CC-52), into the cache make-app.sh takes it from.
        fail_if fetch.ts
        folder="$PWD/build/herdr-core/cache/hc-0.1.23-macos-aarch64"
        mkdir -p "$folder"
        printf '%s\n' '#!/usr/bin/env bash' 'echo 0.1.23' >"$folder/herdr-core"
        chmod +x "$folder/herdr-core"
        echo "Apache License" >"$folder/LICENSE"
        echo "Third-party notices" >"$folder/THIRD-PARTY-NOTICES"
        echo "$folder"
        ;;
      "run build:stub:darwin-arm64")
        mkdir -p dist
        printf '%s\n' '#!/usr/bin/env bash' 'echo "{\"base\":\"http://127.0.0.1:1\"}"' >dist/stub-board-darwin-arm64
        chmod +x dist/stub-board-darwin-arm64
        ;;
      *) exit 1 ;;
    esac
    ;;
  codesign)
    fail_if codesign
    case "$*" in
      # No entitlements, as herdr-core is signed with none (CC-52).
      --display*--entitlements*) ;;
      --display*) echo "Identifier=com.commitcycle.mac" ;;
    esac
    ;;
  otool) echo "      segname __BUN" ;;
  security)
    case "${1:-}" in
      find-generic-password)
        if [ "${STANDIN_PAIRED:-0}" = 1 ]; then
          echo 'keychain: "~/Library/Keychains/login.keychain-db"'
          exit 0
        fi
        echo "security: SecKeychainSearchCopyNext: The specified item could not be found in the keychain." >&2
        exit 44
        ;;
      list-keychains)
        [ "${STANDIN_KEYCHAINS_FAIL:-0}" = 1 ] && exit 1
        if [ "${4:-}" = -s ]; then
          shift 4
          : >"$state/keychains"
          for keychain in "$@"; do printf '    "%s"\n' "$keychain" >>"$state/keychains"; done
        else
          cat "$state/keychains"
        fi
        ;;
    esac
    ;;
  pgrep)
    # pgrep [-U <uid>] -x <name>: CC for Mac as STANDIN_RUNNING says, or as the owner opened it.
    mine=""
    if [ "${1:-}" = -U ]; then mine=1; fi
    for last in "$@"; do :; done
    [ "$last" = CCForMac ] || exit 1
    if [ "${STANDIN_RUNNING:-}" = here ] || [ -f "$state/owner-app" ]; then
      echo 4242
    elif [ "${STANDIN_RUNNING:-}" = elsewhere ] && [ -z "$mine" ]; then
      echo 1
    else
      exit 1
    fi
    ;;
  log)
    echo "2026-12-21 18:00:00.000 I  CCForMac[4242:4243] [com.commitcycle.mac:lifecycle] fonts: registered PlusJakartaSans-Light, PlusJakartaSans-Regular, PlusJakartaSans-Medium, PlusJakartaSans-SemiBold"
    ;;
  plutil) echo AppIcon ;;
  screencapture)
    if [ "${STANDIN_SCREEN:-yes}" = no ]; then
      echo "could not create image from display" >&2
      exit 1
    fi
    for last in "$@"; do :; done
    : >"$last"
    ;;
  ditto)
    [ -d "$4" ] || exit 1
    echo "a zip of $(basename "$4")" >"$5"
    ;;
  open | iconutil | sips | sample | uuidgen | jq | mkfifo) ;;

  # The scripts the steps run.
  make-app.sh)
    fail_if make-app.sh
    app="$2/CC for Mac.app"
    mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources/Fonts"
    # A copy of bash, so that every ps names a process of it by its path in the bundle.
    cp "$(command -v bash)" "$app/Contents/MacOS/CCForMac"
    cp "$1" "$app/Contents/MacOS/cc-core"
    # cc-hook from beside the core, and herdr-core from its fetch, as make-app.sh takes them (CC-52).
    cp "$(dirname "$1")/cc-hook-darwin-arm64" "$app/Contents/MacOS/cc-hook" || exit 1
    cp build/herdr-core/cache/hc-0.1.23-macos-aarch64/herdr-core "$app/Contents/MacOS/herdr-core" || exit 1
    chmod +x "$app/Contents/MacOS/CCForMac" "$app/Contents/MacOS/cc-core" "$app/Contents/MacOS/cc-hook" \
      "$app/Contents/MacOS/herdr-core"
    echo '<plist/>' >"$app/Contents/Info.plist"
    : >"$app/Contents/Resources/AppIcon.icns"
    cp app/Sources/CCStudioModel/Resources/Onboarding.strings "$app/Contents/Resources/"
    cp vendor/design-system/fonts/* "$app/Contents/Resources/Fonts/"
    echo "$app"
    ;;
  restart-smoke.sh | appearance-smoke.sh)
    fail_if "$name"
    keyboard_is_off || {
      echo "keyboard navigation is $(keyboard) while $name runs"
      exit 1
    }
    echo "$name: the stand-in passed"
    ;;
  smoke.sh)
    fail_if smoke.sh
    mkdir -p "$2"
    : >"$2/menu-bar.png"
    # As the app does: a key of its own in its defaults, which nothing puts back but the check.
    defaults_cmd write com.commitcycle.mac "NSStatusItem Preferred Position Item-0" -float 1352
    # As smoke.sh does: the menu bar in dark mode, then light, whatever the Mac was before.
    osascript -e 'tell application "System Events" to tell appearance preferences to set dark mode to false'
    # As an app smoke.sh failed to end would: still running once the script is gone, and started
    # as open starts it, outside the script's own processes.
    (
      "$1/Contents/MacOS/CCForMac" -c 'while :; do sleep 1; done' </dev/null >/dev/null 2>&1 &
      echo "$!" >"$state/stray"
    )
    if [ "${STANDIN_OWNER_OPENS_APP:-0}" = 1 ]; then : >"$state/owner-app"; fi
    hang_if smoke.sh
    if [ "${STANDIN_SCREEN:-yes}" = no ]; then echo "macOS refused a screen capture to this process."; fi
    echo "smoke.sh: the stand-in passed"
    ;;
  check-no-keys.test.sh)
    fail_if check-no-keys.test.sh
    if [ "${STANDIN_ADD_KEYCHAIN:-0}" = 1 ]; then
      printf '    "%s"\n' "/Users/owner/Library/Keychains/added-during-the-run.keychain-db" >>"$state/keychains"
    fi
    if [ "${STANDIN_LEAVE_KEYCHAIN:-0}" = 1 ]; then
      printf '    "%s"\n' "/private/var/folders/xy/T/tmp.check/check-no-keys.keychain-db" >>"$state/keychains"
      kill -KILL $$
    fi
    echo "With nothing planted, check-no-keys.sh printed nothing and answered 0."
    ;;
  capture.sh)
    fail_if capture.sh
    if [ "${GITHUB_ACTIONS:-}" != true ] && [ "${CC_MAC_CHECK:-}" != 1 ]; then
      echo "capture-menu runs only on the CI runner, or from tools/mac-check.sh." >&2
      exit 2
    fi
    mkdir -p "$3"
    if [ "${STANDIN_CAPTURE_REFUSED:-0}" = 1 ]; then
      echo "macOS refused this run: System Events, which opens the menu (automation): not allowed" | tee "$3/refused.txt" >&2
      exit 0
    fi
    : >"$3/counts-light.png"
    ;;
  compare.sh)
    fail_if compare.sh
    [ -f "$2/index.json" ] || exit 1
    : >"$2/canary-default-light-minimum-live.png"
    ;;
  *)
    echo "standin.sh: no stand-in for $name" >&2
    exit 127
    ;;
esac
