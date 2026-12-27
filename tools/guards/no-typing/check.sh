#!/usr/bin/env bash
# The app watches sessions and shows them; it never types into them (CC-8). This fails
# when any source under app/ or core/ uses a way to send input to a session other than
# the person's own keystrokes in the terminal view:
#
# - herdr-core's input methods, as `hc schema` of hc 0.1.23 lists them
#   (herdr-core-0.1.23.tsv): terminal.send, terminal.keys, terminal.interrupt,
#   machine.exec, terminal.run with a template, hello with core, and the hc
#   subcommands that call them (send, keys, interrupt, exec, run with a template);
# - the Herdr app's terminal.paste and terminal.send_key;
# - CGEventPost and the other ways to post key events, NSAppleScript, osascript and
#   System Events, TIOCSTI, and tmux's send-keys or screen's stuff;
# - herdr-core input frames (terminal.attach without observe, `hc attach`, a viewer's
#   automatic input) outside the one terminal view module that guard.conf names;
# - inside that view (CC-61), any byte the person did not type: a send or a feed other than
#   SwiftTerm's own pass-through, a paste, text or a key command of the view's own, a write to
#   a descriptor, an answer to a session's clipboard read, or a program the core did not name.
#
#   tools/guards/no-typing/check.sh [repository root]
#
# The match is on the text, comments included: a comment that names one of these fails
# too. Say it in a README instead: Markdown is not read. It reads text, not Swift or
# TypeScript: a method name put together at run time from pieces names nothing here,
# and is not caught. What it reads, the exceptions it keeps, and the files that name CC's own
# terminal.attach (CC-61), are in guard.conf.
set -euo pipefail

here="$(cd "$(dirname "$0")" && pwd)"
root="${1:-$(cd "$here/../../.." && pwd)}"
config="${CC_NO_TYPING_CONFIG:-$here/guard.conf}"
if [ ! -d "$root" ]; then
  echo "No directory at $root." >&2
  exit 2
fi
if [ ! -f "$config" ]; then
  echo "No guard.conf at $config." >&2
  exit 2
fi

view=""
scans=()
skips=()
allows=()
methods=()
while IFS= read -r line || [ -n "$line" ]; do
  case "$line" in '' | '#'*) continue ;; esac
  read -r keyword value rest <<<"$line"
  case "$keyword" in
    terminal-view) view="${value%/}" ;;
    scan) scans+=("${value%/}") ;;
    skip) skips+=("${value%/}") ;;
    allow)
      rule="${rest%% *}"
      if [ -z "$rule" ] || [ "$rule" = "$rest" ]; then
        echo "guard.conf: an allow line names a path, a rule and a reason: $line" >&2
        exit 2
      fi
      allows+=(--allow "${value%/}=$rule")
      ;;
    cc-method)
      # CC's own method `value`, which the file `rest` names (CC-61).
      if [ -z "$value" ] || [ -z "$rest" ] || [ "${rest% *}" != "$rest" ]; then
        echo "guard.conf: a cc-method line names a method and one file: $line" >&2
        exit 2
      fi
      methods+=(--cc-method "$rest=$value")
      ;;
    *)
      echo "guard.conf: unknown setting $keyword" >&2
      exit 2
      ;;
  esac
done <"$config"
if [ -z "$view" ] || [ "${#scans[@]}" -eq 0 ]; then
  echo "guard.conf names no terminal-view or no scan." >&2
  exit 2
fi

prune=()
for skip in "${skips[@]}"; do
  prune+=(-path "$root/$skip" -o)
done
prune+=(-false)

trees=()
for scan in "${scans[@]}"; do
  if [ ! -d "$root/$scan" ]; then
    echo "No $scan/ under $root." >&2
    exit 2
  fi
  trees+=("$root/$scan")
done

# A symbolic link brings in code this check does not read, and SwiftPM compiles what
# it points to.
links="$(find "${trees[@]}" \( "${prune[@]}" \) -prune -o -type l -print | sort)"
if [ -n "$links" ]; then
  echo "app/ or core/ holds symbolic links, which bring in code this check does not read:" >&2
  printf '%s\n' "${links//$root\//}" >&2
  exit 1
fi

# Source, scripts and the data they speak, and any file that starts with #!. Not
# Markdown, pictures, fonts or lock files.
files=()
while IFS= read -r -d '' file; do
  case "$file" in
    *.swift | *.m | *.mm | *.h | *.c | *.cc | *.cpp | *.cxx | *.hh | *.hpp | *.hxx | *.ts | *.tsx | *.mts | *.cts \
      | *.js | *.jsx | *.mjs | *.cjs | *.sh | *.bash | *.zsh | *.command | *.py | *.rb | *.pl | *.json | *.plist \
      | *.entitlements | *.xcconfig | *.yml | *.yaml | *.toml | *.applescript | *.scpt)
      files+=("${file#"$root"/}")
      ;;
    *)
      if [ "$(head -c 2 "$file")" = '#!' ]; then
        files+=("${file#"$root"/}")
      fi
      ;;
  esac
done < <(find "${trees[@]}" \( "${prune[@]}" \) -prune -o \( -type f -o -type d -name '*.scptd' \) -print0 | sort -z)

if [ "${#files[@]}" -eq 0 ]; then
  echo "No source files under ${scans[*]}." >&2
  exit 2
fi

status=0
found="$(perl "$here/rules.pl" --root "$root" --view "$view" ${allows[@]+"${allows[@]}"} ${methods[@]+"${methods[@]}"} -- "${files[@]}")" || status=$?
if [ "$status" -ne 0 ]; then
  echo "perl could not read the sources (status $status)." >&2
  exit 2
fi

if [ -n "$found" ]; then
  echo "The app never types into a session: only the person's own keys in the terminal view, $view/, reach one. These lines type, or could:" >&2
  printf '%s\n' "$found" >&2
  exit 1
fi
if [ -d "$root/$view" ]; then
  where="Input frames come only from $view/."
else
  where="The terminal view, $view/, does not exist yet: no source sends input frames."
fi
echo "No source under ${scans[*]} types into a session: ${#files[@]} files checked. $where"
