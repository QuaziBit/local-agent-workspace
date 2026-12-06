#!/usr/bin/env bash
#
# known-pristine.sh — release tooling for setup.sh --upgrade
#
# setup.sh --upgrade replaces a generated file only when it can tell
# the file was never edited. For installs made before the manifest
# existed (or whose manifest is gone) it relies on a table inside
# setup.sh: the hashes of generated files as EARLIER releases wrote
# them. This script maintains that table.
#
# Run it when a release changes any embedded file, BEFORE publishing,
# passing the setup.sh of the release(s) being superseded:
#
#   known-pristine.sh <old-setup.sh> [<older-setup.sh> ...]            print the lines to add
#   known-pristine.sh --write <old-setup.sh> [<older-setup.sh> ...]    update setup.sh in place
#
# What it does: bootstraps each old setup.sh and the current one into
# throwaway folders (a temp HOME each, nothing of yours is touched),
# and for every generated file whose old content differs from the
# current one, emits "<sha256>  <relative path>". Lines already in the
# table are kept, so the table only ever grows. Scaffolds are skipped
# (they are yours and never replaced).
#
# Needs: bash, git, sha256sum. Docker is not needed (the old scripts'
# docker checks fail harmlessly after the files are written).

set -euo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
CURRENT="$HERE/setup.sh"
WRITE=0
if [ "${1:-}" = "--write" ]; then WRITE=1; shift; fi
[ "$#" -ge 1 ] || { sed -n '2,25p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//'; exit 2; }
for f in "$@"; do [ -f "$f" ] || { echo "not a file: $f" >&2; exit 2; }; done

WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT

generate() {  # $1 = setup.sh, $2 = fresh HOME; leaves $2/workspace
  mkdir -p "$2"
  ( export HOME="$2"; unset INIT_WORKSPACE_ROOT
    git config --global user.email "release@example.com"
    git config --global user.name "Release Tooling"
    bash "$1" >/dev/null 2>&1 || true )
  [ -d "$2/workspace/infrastructure" ] || { echo "could not generate a tree from $1" >&2; exit 1; }
}

generate "$CURRENT" "$WORK/current"
MAN="$WORK/current/workspace/infrastructure/.generated-manifest"
[ -s "$MAN" ] || { echo "current setup.sh wrote no manifest" >&2; exit 1; }

# lines already in the table
sed -n "/^  grep -qxF .* << 'KNOWN_PRISTINE_EOF'\$/,/^KNOWN_PRISTINE_EOF\$/p" "$CURRENT" \
  | sed '1d;$d' | grep -E '^[0-9a-f]{64}  [^ ]' > "$WORK/table" || true

n=0
for old in "$@"; do
  n=$((n+1))
  generate "$(realpath "$old")" "$WORK/old$n"
  while IFS= read -r line; do
    cur_sha="${line:0:64}"; rel="${line:66}"
    f="$WORK/old$n/workspace/$rel"
    [ -f "$f" ] || continue
    old_sha="$(sha256sum "$f" | cut -d' ' -f1)"
    [ "$old_sha" = "$cur_sha" ] || echo "$old_sha  $rel" >> "$WORK/table"
  done < "$MAN"
done

# never list a hash that equals the current content of that path
sort -u -k2 -k1 "$WORK/table" | grep -vxFf "$MAN" > "$WORK/final" || true

if [ "$WRITE" = "0" ]; then cat "$WORK/final"; exit 0; fi
awk -v tbl="$WORK/final" '
  /^  grep -qxF .* << .KNOWN_PRISTINE_EOF.$/ { print; while ((getline l < tbl) > 0) print l; skip=1; next }
  /^KNOWN_PRISTINE_EOF$/ { skip=0 }
  !skip { print }' "$CURRENT" > "$WORK/setup.new"
bash -n "$WORK/setup.new"
cat "$WORK/setup.new" > "$CURRENT"
echo "setup.sh: known-pristine table now has $(wc -l < "$WORK/final") line(s)"
