#!/usr/bin/env bash
#
# mask-addresses.sh — replace machine-specific values in the copy you publish
#
# For the two-copy setup: one working copy keeps your real addresses,
# a second one is what gets pushed. Run this in the SECOND one before
# committing. It replaces, in place:
#   - every machine-specific IPv4 address (exactly what
#     check-addresses.sh reports) with a placeholder
#   - the value of any `password_hash:` line in a YAML file
#
#   scripts/mask-addresses.sh                 show what would change (changes nothing)
#   scripts/mask-addresses.sh --apply         do it, then run check-addresses.sh
#   scripts/mask-addresses.sh --apply <address>='<hotspot-ip>'
#                                             choose the placeholder for an address
#   scripts/mask-addresses.sh [--apply] <folder>   another folder than this repo
#
# Placeholders: an address you name gets the placeholder you give;
# any other private-range address (10.x, 172.16-31.x, 192.168.x)
# becomes <desktop-ip>, anything else <ip-address>. Loopback, 0.0.0.0,
# the documentation ranges and address-allowlist.txt are left alone.
#
# Safety:
#   - without --apply nothing is written
#   - --apply only works in a git repository (git is the undo:
#     `git diff` to review, `git checkout -- <file>` to take it back)
#   - --apply refuses a repository with no remote, because that is
#     what the private working copy looks like; --force overrides
#
# Works in Git Bash on Windows and in WSL. Line endings are kept.

set -euo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
CHECK="$HERE/check-addresses.sh"
APPLY=0; FORCE=0; ROOT=""
MAP_ADDR=(); MAP_TO=()
usage() { sed -n '2,31p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//'; }
for a in "$@"; do
  case "$a" in
    --apply) APPLY=1 ;;
    --force) FORCE=1 ;;
    -h|--help) usage; exit 0 ;;
    *=*)
      if [[ "${a%%=*}" =~ ^[0-9]{1,3}(\.[0-9]{1,3}){3}$ ]] && [ -n "${a#*=}" ]; then
        MAP_ADDR+=("${a%%=*}"); MAP_TO+=("${a#*=}")
      else
        echo "not an ADDRESS=PLACEHOLDER pair: $a" >&2; exit 2
      fi ;;
    -*) echo "unknown option: $a" >&2; exit 2 ;;
    *) [ -z "$ROOT" ] || { echo "only one folder, please" >&2; exit 2; }; ROOT="$a" ;;
  esac
done
ROOT="${ROOT:-$(dirname "$HERE")}"
[ -d "$ROOT" ] || { echo "not a folder: $ROOT" >&2; exit 2; }
[ -f "$CHECK" ] || { echo "check-addresses.sh not found next to this script" >&2; exit 2; }
cd "$ROOT"

in_git=0
git rev-parse --is-inside-work-tree >/dev/null 2>&1 && in_git=1
if [ "$APPLY" = "1" ]; then
  if [ "$in_git" = "0" ]; then
    echo "REFUSING --apply: $ROOT is not a git repository, so there would be no undo." >&2
    exit 1
  fi
  if [ -z "$(git remote)" ] && [ "$FORCE" = "0" ]; then
    echo "REFUSING --apply: this repository has no remote, which is what the private" >&2
    echo "working copy looks like. Masking belongs in the copy you push." >&2
    echo "If this really is the copy to mask, add --force." >&2
    exit 1
  fi
fi

placeholder_for() {
  local i
  for i in "${!MAP_ADDR[@]}"; do
    [ "${MAP_ADDR[$i]}" != "$1" ] || { printf '%s' "${MAP_TO[$i]}"; return 0; }
  done
  case "$1" in
    10.*|192.168.*|172.1[6-9].*|172.2[0-9].*|172.3[01].*) printf '<desktop-ip>' ;;
    *) printf '<ip-address>' ;;
  esac
}
sed_escape_re()  { printf '%s' "$1" | sed 's/[.[\*^$/]/\\&/g'; }
sed_escape_rep() { printf '%s' "$1" | sed 's/[&/\\]/\\&/g'; }

found="$(mktemp)"; trap 'rm -f "$found"' EXIT
bash "$CHECK" "$ROOT" > "$found" 2>/dev/null || true

changed=0
echo "== addresses =="
# lines look like: path:line: address
if grep -qE ':[0-9]+: [0-9]{1,3}(\.[0-9]{1,3}){3}$' "$found"; then
  while IFS= read -r f; do
    [ -n "$f" ] || continue
    addrs="$(grep -F "$f:" "$found" | grep -E "^$(printf '%s' "$f" | sed 's/[.[\*^$]/\\&/g'):[0-9]+: " | sed -E 's/^.*: //' | sort -u)"
    while IFS= read -r addr; do
      [ -n "$addr" ] || continue
      to="$(placeholder_for "$addr")"
      n="$(grep -cE "(^|[^0-9.])$(sed_escape_re "$addr")(\$|[^0-9.])" "$f" || true)"
      if [ "$APPLY" = "1" ]; then
        # twice: two addresses separated by a single character share it
        sed -i -E -e "s/(^|[^0-9.])$(sed_escape_re "$addr")(\$|[^0-9.])/\1$(sed_escape_rep "$to")\2/g" \
                  -e "s/(^|[^0-9.])$(sed_escape_re "$addr")(\$|[^0-9.])/\1$(sed_escape_rep "$to")\2/g" "$f"
        echo "  masked   $f: $addr -> $to ($n line(s))"
      else
        echo "  would mask   $f: $addr -> $to ($n line(s))"
      fi
      changed=$((changed + 1))
    done <<< "$addrs"
  done < <(grep -E ':[0-9]+: [0-9]{1,3}(\.[0-9]{1,3}){3}$' "$found" | sed -E 's/:[0-9]+: [0-9.]+$//' | sort -u)
else
  echo "  none found"
fi

echo "== password hashes =="
HASH_PLACEHOLDER='"<paste the hash printed by: run.sh dashboard_auth>"'
hashes=0
list_yaml() {
  if [ "$in_git" = "1" ]; then
    git ls-files --cached --others --exclude-standard -- '*.yaml' '*.yml'
  else
    find . -type f \( -name '*.yaml' -o -name '*.yml' \) -not -path '*/.git/*' | sed 's|^\./||'
  fi
}
while IFS= read -r f; do
  [ -f "$f" ] || continue
  # a real value: anything after the colon that is not already a <placeholder>
  if grep -qE '^[[:space:]]*password_hash:[[:space:]]*"?[^"<[:space:]]' "$f"; then
    hashes=$((hashes + 1)); changed=$((changed + 1))
    if [ "$APPLY" = "1" ]; then
      sed -i -E "s/^([[:space:]]*password_hash:[[:space:]]*)\"?[^\"<[:space:]][^\r]*/\1$(sed_escape_rep "$HASH_PLACEHOLDER")/" "$f"
      echo "  masked   $f: password_hash"
    else
      echo "  would mask   $f: password_hash"
    fi
  fi
done < <(list_yaml)
[ "$hashes" -gt 0 ] || echo "  none found"

echo
if [ "$changed" -eq 0 ]; then
  echo "Nothing to mask."
  exit 0
fi
if [ "$APPLY" = "0" ]; then
  echo "$changed item(s) would be masked. Nothing was changed; add --apply to do it."
  exit 0
fi
echo "$changed item(s) masked. Review with: git diff"
echo
echo "== check-addresses.sh =="
bash "$CHECK" "$ROOT"
