#!/usr/bin/env bash
# The test of tools/check-no-keys.sh, for a macOS runner (CC-5). It plants each kind of
# secret the check looks for, a machine key's shape, a poll token's shape and the value of
# a key the Keychain holds for the app, in each place the check searches: Application
# Support, Caches, Preferences, the diagnostic reports and the unified log. The check must
# name each one, in each place, and nothing outside CC for Mac's names, and print no secret.
# First, with nothing planted, it must print nothing.
#
#   tools/check-no-keys.test.sh
#
# It makes a keychain of its own, which `security` may read without asking, and deletes
# it at the end; it writes three lines to the unified log, from processes named CCForMac
# and cc-core and under the app's subsystem; and it reads no keychain of the user's.
set -euo pipefail

here="$(cd "$(dirname "$0")" && pwd)"
check="$here/check-no-keys.sh"
work="$(mktemp -d)"
keychain="$work/check-no-keys.keychain-db"
cleanup() {
  security delete-keychain "$keychain" >/dev/null 2>&1 || true
  rm -rf "$work"
}
trap cleanup EXIT

fail() {
  echo "check-no-keys.test.sh: $1" >&2
  if [ -f "$work/output" ]; then
    echo "--- check-no-keys.sh printed:" >&2
    # Never a secret: the planted ones are replaced by their kind.
    sed -e "s/$key/<the planted key>/g" -e "s/$token/<the planted token>/g" -e "s/$stored/<the stored value>/g" \
      "$work/output" >&2
  fi
  exit 1
}

hex32() { uuidgen | tr -d '-' | tr 'A-F' 'a-f'; }
key="ccm_$(hex32)"
token="pair_$(hex32)"
# A key's value of neither shape: the check finds it only because the Keychain holds it.
stored="planted-$(uuidgen)"

lib="$work/Library"
sys="$work/SystemLibrary"
mkdir -p "$lib/Application Support/com.commitcycle.mac" "$lib/Caches" "$lib/Preferences/ByHost" \
  "$lib/Logs/DiagnosticReports/Retired" "$sys/Logs/DiagnosticReports"
echo '{"window":"pairing"}' >"$lib/Application Support/com.commitcycle.mac/state.json"
# A secret under another app's name is not CC for Mac's to report, before or after.
mkdir -p "$lib/Caches/com.example.other"
echo "$key $token $stored" >"$lib/Caches/com.example.other/cache"

security create-keychain -p check-no-keys "$keychain"
security set-keychain-settings "$keychain"
security unlock-keychain -p check-no-keys "$keychain"
security add-generic-password -s com.commitcycle.mac.machine-key -a planted/board -w "$stored" \
  -T /usr/bin/security "$keychain"

run_check() {
  set +e
  CC_CHECK_LIBRARY="$lib" CC_CHECK_SYSTEM_LIBRARY="$sys" CC_CHECK_KEYCHAIN="$keychain" "$check" 15m \
    >"$work/output" 2>&1
  answer=$?
  set -e
}

# Nothing planted, and the key's value is nowhere: nothing printed, and status 0.
run_check
[ "$answer" = 0 ] || fail "with nothing planted, it answered $answer, not 0"
[ ! -s "$work/output" ] || fail "with nothing planted, it printed something"
echo "With nothing planted, check-no-keys.sh printed nothing and answered 0."

# Each kind in each place.
plant() {
  mkdir -p "$(dirname "$1")"
  printf 'planted by check-no-keys.test.sh: %s\n' "$2" >"$1"
}
plant "$lib/Application Support/com.commitcycle.mac/machine-key.log" "$key"
plant "$lib/Application Support/CC for Mac/poll-token.log" "$token"
plant "$lib/Application Support/cc-core/stored-key.log" "$stored"
plant "$lib/Caches/com.commitcycle.mac/nested/machine-key.db" "$key"
plant "$lib/Caches/CCForMac/poll-token.db" "$token"
plant "$lib/Caches/cc-core/stored-key.db" "$stored"
plant "$lib/Logs/DiagnosticReports/CCForMac-2026-12-12-101010.ips" "$key"
plant "$sys/Logs/DiagnosticReports/cc-core-2026-12-12-101010.ips" "$token"
plant "$lib/Logs/DiagnosticReports/Retired/CCForMac-2026-12-11-090909.ips" "$stored"

# Binary property lists. The third string is not ASCII, so the list holds it in UTF-16,
# and only plutil's XML shows the value.
preference() {
  printf '%s\n' '<?xml version="1.0" encoding="UTF-8"?>' \
    '<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">' \
    "<plist version=\"1.0\"><dict><key>planted</key><string>$2</string></dict></plist>" >"$1"
  plutil -convert binary1 "$1"
}
preference "$lib/Preferences/com.commitcycle.mac.plist" "$key"
preference "$lib/Preferences/ByHost/com.commitcycle.mac.0A1B2C3D.plist" "$token"
preference "$lib/Preferences/com.commitcycle.mac.planted.plist" "CC for Mac · $stored"

# The unified log: a program that logs its second argument, publicly, under the subsystem
# its first names, or the process's own log for "".
cat >"$work/planter.swift" <<'EOF'
import os

let arguments = CommandLine.arguments
let log = arguments[1].isEmpty ? Logger() : Logger(subsystem: arguments[1], category: "check-no-keys-test")
log.error("planted by check-no-keys.test.sh: \(arguments[2], privacy: .public)")
EOF
mkdir -p "$work/bin"
swiftc -o "$work/bin/planter" "$work/planter.swift"
cp "$work/bin/planter" "$work/bin/CCForMac"
cp "$work/bin/planter" "$work/bin/cc-core"
"$work/bin/CCForMac" "" "$key"
"$work/bin/cc-core" "" "$token"
"$work/bin/planter" com.commitcycle.mac.check-no-keys-test "$stored"
logged=0
for _ in $(seq 1 30); do
  logged="$(log show --last 5m --style compact --predicate 'eventMessage CONTAINS "planted by check-no-keys.test.sh"' 2>/dev/null |
    grep -c "planted by check-no-keys.test.sh" || true)"
  [ "$logged" -ge 3 ] && break
  sleep 1
done
[ "$logged" -ge 3 ] || fail "the unified log shows $logged of the 3 planted lines after 30 s"

run_check
[ "$answer" = 1 ] || fail "with every kind planted, it answered $answer, not 1"
for secret in "$key" "$token" "$stored"; do
  if grep -qF -- "$secret" "$work/output"; then fail "it printed a secret"; fi
done
if grep -q "com.example.other" "$work/output"; then fail "it reported a file that is not CC for Mac's"; fi

shape_key="a machine key's shape (ccm_ and 32 hex digits)"
shape_token="a poll token's shape (pair_ and 32 hex digits)"
value="the value of the key for planted/board"
expect() {
  grep -qxF "check-no-keys: $1: $2" "$work/output" || fail "it did not report $2 in $1"
}
expect "$lib/Application Support/com.commitcycle.mac/machine-key.log" "$shape_key"
expect "$lib/Application Support/CC for Mac/poll-token.log" "$shape_token"
expect "$lib/Application Support/cc-core/stored-key.log" "$value"
expect "$lib/Caches/com.commitcycle.mac/nested/machine-key.db" "$shape_key"
expect "$lib/Caches/CCForMac/poll-token.db" "$shape_token"
expect "$lib/Caches/cc-core/stored-key.db" "$value"
expect "$lib/Preferences/com.commitcycle.mac.plist" "$shape_key"
expect "$lib/Preferences/ByHost/com.commitcycle.mac.0A1B2C3D.plist" "$shape_token"
expect "$lib/Preferences/com.commitcycle.mac.planted.plist, in XML" "$value"
expect "$lib/Logs/DiagnosticReports/CCForMac-2026-12-12-101010.ips" "$shape_key"
expect "$sys/Logs/DiagnosticReports/cc-core-2026-12-12-101010.ips" "$shape_token"
expect "$lib/Logs/DiagnosticReports/Retired/CCForMac-2026-12-11-090909.ips" "$value"
expect "the unified log (last 15m)" "$shape_key"
expect "the unified log (last 15m)" "$shape_token"
expect "the unified log (last 15m)" "$value"

echo "With each kind planted in each place, check-no-keys.sh answered 1 and named each, and no secret:"
sed -e "s|$work|<test folder>|g" "$work/output"
