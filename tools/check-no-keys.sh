#!/usr/bin/env bash
# Searches the places CC for Mac and its core could leave a secret, and prints nothing when
# none holds one (CC-5). A machine key opens its board in full and never expires, and a
# pairing's poll token is as secret: both belong in the Keychain, and in the core's memory
# while it pairs, and nowhere else.
#
#   tools/check-no-keys.sh [how far back to read the unified log, as `log show --last`
#                          takes it: 1d by default]
#
# What it looks for, in each place:
#   - the shape of a machine key, ccm_ and 32 hexadecimal digits, and of a poll token,
#     pair_ and 32 hexadecimal digits;
#   - the value of every key the Keychain holds for CC for Mac, whatever its shape.
#
# How it gets each key's value without printing it: it lists the Keychain's items with
# `security dump-keychain`, which gives their names and never a secret, and for each of
# the app's (service com.commitcycle.mac.machine-key) reads the value with
# `security find-generic-password -w` into this script's memory. Each value reaches grep
# through a pipe, as the patterns it reads (`grep -F -f <(printf …)`, printf being bash's
# own): never in an argument another process can list, a file, or this script's output.
# macOS asks once per key whether `security` may read it: choose Allow, not Always Allow.
#
# The places, in ~/Library, under CC for Mac's and its core's own names
# (com.commitcycle.mac…, CC for Mac…, CCForMac…, cc-core…):
#   - Application Support and Caches: every file in the app's and the core's folders;
#   - Preferences, and Preferences/ByHost: the app's property lists, byte for byte and as
#     plutil writes them out in XML, where a string that is not ASCII is readable;
#   - Logs/DiagnosticReports, its Retired folder, and /Library/Logs/DiagnosticReports:
#     the app's and the core's crash, hang and spin reports;
#   - the unified log, with `log show --info --debug` over the app's and the core's
#     processes (CCForMac, cc-core) and the app's subsystem (com.commitcycle.mac…).
#
# It names each place and what it found there, never the secret. Exit status: 0 when every
# place was read and none holds a secret, with nothing printed; 1 when one does; 2 when a
# place, or a key's value, could not be read.
#
# CC_CHECK_LIBRARY (~/Library), CC_CHECK_SYSTEM_LIBRARY (/Library) and CC_CHECK_KEYCHAIN
# (the user's keychains) point it elsewhere, for its test: tools/check-no-keys.test.sh.
set -uo pipefail

window="${1:-1d}"
if ! [[ "$window" =~ ^[0-9]+[mhd]$ ]]; then
  echo "usage: check-no-keys.sh [how far back to read the unified log, such as 30m, 2h or 1d]" >&2
  exit 2
fi
library="${CC_CHECK_LIBRARY:-$HOME/Library}"
system_library="${CC_CHECK_SYSTEM_LIBRARY:-/Library}"
service="com.commitcycle.mac.machine-key"
machine_key='ccm_[0-9A-Fa-f]{32}'
poll_token='pair_[0-9A-Fa-f]{32}'

status=0
found() {
  echo "check-no-keys: $1: $2"
  status=1
}
unread() {
  echo "check-no-keys: $1"
  [ "$status" = 1 ] || status=2
}

# The keychains to read: the one the test names, or the user's search list.
keychains=()
if [ -n "${CC_CHECK_KEYCHAIN:-}" ]; then
  keychains=("$CC_CHECK_KEYCHAIN")
else
  while IFS= read -r line; do
    line="${line#"${line%%[![:space:]]*}"}"
    line="${line#\"}"
    line="${line%\"}"
    [ -n "$line" ] && keychains+=("$line")
  done < <(security list-keychains -d user 2>/dev/null)
fi

# Every key the app holds: its account, tenant/repo or tenant/repo#previous…, and its value.
accounts=()
values=()
if [ "${#keychains[@]}" = 0 ]; then
  unread "the Keychain: security listed no keychain, so no key's value was searched for"
elif ! listing="$(security dump-keychain "${keychains[@]}" 2>/dev/null </dev/null)"; then
  unread "the Keychain: security could not list its items, so no key's value was searched for"
else
  while IFS= read -r account; do
    [ -n "$account" ] || continue
    if value="$(security find-generic-password -s "$service" -a "$account" -w "${keychains[@]}" 2>/dev/null </dev/null)" &&
      [ -n "$value" ]; then
      accounts+=("$account")
      values+=("$value")
    else
      unread "the Keychain: the key for $account could not be read, so its value was not searched for"
    fi
  done < <(printf '%s\n' "$listing" | awk -v service="$service" '
    function flush() { if (svce == service && acct != "") print acct; acct = ""; svce = "" }
    /^keychain: / { flush() }
    /^ *"acct"<blob>="/ { acct = $0; sub(/^ *"acct"<blob>="/, "", acct); sub(/"$/, "", acct) }
    /^ *"svce"<blob>="/ { svce = $0; sub(/^ *"svce"<blob>="/, "", svce); sub(/"$/, "", svce) }
    END { flush() }')
fi
unset listing value

# scan_file <file>: reports each secret the file's bytes hold.
scan_file() {
  local file="$1" i answer
  LC_ALL=C grep -Eqa "$machine_key" "$file" 2>/dev/null
  answer=$?
  if [ "$answer" = 2 ]; then
    unread "$file: could not be read"
    return
  fi
  [ "$answer" = 0 ] && found "$file" "a machine key's shape (ccm_ and 32 hex digits)"
  LC_ALL=C grep -Eqa "$poll_token" "$file" 2>/dev/null && found "$file" "a poll token's shape (pair_ and 32 hex digits)"
  for ((i = 0; i < ${#values[@]}; i++)); do
    LC_ALL=C grep -Fqa -f <(printf '%s\n' "${values[$i]}") "$file" 2>/dev/null &&
      found "$file" "the value of the key for ${accounts[$i]}"
  done
}

# scan_text <label> <text>: reports each secret a text holds. grep counts, reading the text
# to its end, so that printf never writes to a pipe grep has left.
scan_text() {
  local label="$1" text="$2" i count
  count="$(printf '%s' "$text" | LC_ALL=C grep -Eca "$machine_key")"
  [ "${count:-0}" != 0 ] && found "$label" "a machine key's shape (ccm_ and 32 hex digits)"
  count="$(printf '%s' "$text" | LC_ALL=C grep -Eca "$poll_token")"
  [ "${count:-0}" != 0 ] && found "$label" "a poll token's shape (pair_ and 32 hex digits)"
  for ((i = 0; i < ${#values[@]}; i++)); do
    count="$(printf '%s' "$text" | LC_ALL=C grep -Fca -f <(printf '%s\n' "${values[$i]}"))"
    [ "${count:-0}" != 0 ] && found "$label" "the value of the key for ${accounts[$i]}"
  done
}

# Every file in a folder that is the app's or the core's by its name, at the top of `root`,
# each NUL-terminated. A place find could not read in full comes as an empty record, then
# what to say of it: this runs apart from the script, so the reader reports it.
own_files() {
  local root="$1"
  [ -d "$root" ] || return 0
  if ! [ -r "$root" ] || ! [ -x "$root" ]; then
    printf '\0%s\0' "$root: could not be read"
    return 0
  fi
  find "$root" -mindepth 1 -maxdepth 1 \
    \( -name 'com.commitcycle.mac*' -o -name 'CC for Mac*' -o -name 'CCForMac*' -o -name 'cc-core*' \) \
    -print0 2>/dev/null | while IFS= read -r -d '' entry; do
    find "$entry" -type f -print0 2>/dev/null || printf '\0%s\0' "$entry: could not be read in full"
  done
}

# Application Support and Caches.
for root in "$library/Application Support" "$library/Caches"; do
  while IFS= read -r -d '' file; do
    if [ -z "$file" ]; then
      IFS= read -r -d '' file
      unread "$file"
      continue
    fi
    scan_file "$file"
  done < <(own_files "$root")
done

# Preferences: the app's property lists, byte for byte and in XML.
for root in "$library/Preferences" "$library/Preferences/ByHost"; do
  [ -d "$root" ] || continue
  if ! [ -r "$root" ] || ! [ -x "$root" ]; then
    unread "$root: could not be read"
    continue
  fi
  while IFS= read -r -d '' file; do
    scan_file "$file"
    if xml="$(plutil -convert xml1 -o - "$file" 2>/dev/null)"; then
      scan_text "$file, in XML" "$xml"
    fi
  done < <(find "$root" -mindepth 1 -maxdepth 1 -type f -name 'com.commitcycle.mac*' -print0 2>/dev/null)
done
unset xml

# The app's and the core's crash, hang and spin reports, in Retired and any other folder
# inside too. A folder find could not read comes as an empty record, then what to say of
# it, as from own_files.
for root in "$library/Logs/DiagnosticReports" "$system_library/Logs/DiagnosticReports"; do
  [ -d "$root" ] || continue
  if ! [ -r "$root" ] || ! [ -x "$root" ]; then
    unread "$root: could not be read"
    continue
  fi
  while IFS= read -r -d '' file; do
    if [ -z "$file" ]; then
      IFS= read -r -d '' file
      unread "$file"
      continue
    fi
    scan_file "$file"
  done < <(
    find "$root" -maxdepth 2 -type f \( -name 'CCForMac*' -o -name 'cc-core*' -o -name 'CC for Mac*' \) -print0 2>/dev/null ||
      printf '\0%s\0' "$root: could not be read in full")
done

# The unified log: whatever the app's and the core's processes, or the app's subsystem, logged.
predicate='process == "CCForMac" OR process == "cc-core" OR subsystem BEGINSWITH "com.commitcycle.mac"'
if log_text="$(log show --style compact --info --debug --last "$window" --predicate "$predicate" 2>/dev/null)"; then
  scan_text "the unified log (last $window)" "$log_text"
else
  unread "the unified log (last $window): log show failed, so it was not searched"
fi
unset log_text

exit "$status"
