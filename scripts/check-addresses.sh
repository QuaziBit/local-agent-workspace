#!/usr/bin/env bash
#
# check-addresses.sh — fail if a machine-specific IP address is in the repo
#
# The rule (handoff.md, Working rules): docs and scripts contain no
# machine-specific addresses. This is the check that used to be done
# by eye before a commit. CI runs it on every push; run it yourself
# before committing:
#
#   scripts/check-addresses.sh            scan the repo this script is in
#   scripts/check-addresses.sh <folder>   scan another folder
#
# In a git repository it scans tracked files and new files that are
# not ignored; otherwise every file. Reports each IPv4-shaped string except:
#   - loopback (127.x.x.x) and 0.0.0.0
#   - the ranges reserved for documentation
#     (192.0.2.x, 198.51.100.x, 203.0.113.x)
#   - entries in scripts/address-allowlist.txt (things that look like
#     an address and are the same on every machine: public DNS
#     resolvers, a kernel version string)
# Exit 0 = clean, 1 = something found (listed as file:line: address).
#
# Use a placeholder such as <desktop-ip> in docs and examples instead;
# mask-addresses.sh does that replacement for you in the copy you
# publish.

set -euo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT="${1:-$(dirname "$HERE")}"
ALLOW="${ADDRESS_ALLOWLIST:-$HERE/address-allowlist.txt}"
[ -d "$ROOT" ] || { echo "not a folder: $ROOT" >&2; exit 2; }
cd "$ROOT"

allowed="$(mktemp)"; found="$(mktemp)"
trap 'rm -f "$allowed" "$found"' EXIT
if [ -f "$ALLOW" ]; then
  sed -e 's/#.*//' -e 's/[[:space:]]//g' "$ALLOW" | grep -E '^[0-9]{1,3}(\.[0-9]{1,3}){3}$' > "$allowed" || true
fi

list_files() {
  if git rev-parse --is-inside-work-tree >/dev/null 2>&1; then
    # tracked files plus new ones not yet added (and not ignored): a
    # file is usually checked right before `git add`
    git ls-files -z --cached --others --exclude-standard
  else
    find . -type f -not -path '*/.git/*' -print0
  fi
}

while IFS= read -r -d '' f; do
  case "$f" in LICENSE|./LICENSE) continue ;; esac
  [ -f "$f" ] || continue
  # -I: skip binary files; -o with -n: one "line:address" per match.
  # Not preceded or followed by a digit or dot, so 1.2.3.4.5 and
  # version strings with five parts are not half-matched.
  grep -InoE '(^|[^0-9.])[0-9]{1,3}(\.[0-9]{1,3}){3}($|[^0-9.])' "$f" 2>/dev/null \
    | sed -E 's/^([0-9]+):[^0-9]*([0-9.]*[0-9]).*$/\1 \2/' \
    | while read -r line addr; do
        case "$addr" in
          127.*|0.0.0.0|192.0.2.*|198.51.100.*|203.0.113.*) continue ;;
        esac
        grep -qxF "$addr" "$allowed" && continue
        echo "${f#./}:$line: $addr"
      done || true    # grep exits 1 on a file with no match; that is the normal case
done < <(list_files) > "$found"

if [ -s "$found" ]; then
  cat "$found"
  echo
  echo "$(wc -l < "$found") address(es) found. Replace each with a placeholder (<desktop-ip>)," >&2
  echo "or, if it is the same on every machine, add it to $(basename "$ALLOW") with a reason." >&2
  exit 1
fi
echo "no machine-specific addresses found"
