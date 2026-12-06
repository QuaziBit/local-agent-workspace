#!/usr/bin/env bats
#
# check-addresses.bats — tests for check-addresses.sh
#
# Run from the scripts folder:  bats check-addresses.bats
# Each test scans a throwaway folder; the real repo is never touched.

CHECK="$(cd "$(dirname "$BATS_TEST_FILENAME")" && pwd)/check-addresses.sh"

setup() {
  T="$(mktemp -d)"
  export HOME="$T/home"; mkdir -p "$HOME" "$T/repo/notes"
  R="$T/repo"
  ALLOWFILE="$T/allow.txt"; : > "$ALLOWFILE"
  export ADDRESS_ALLOWLIST="$ALLOWFILE"
  # Test addresses are assembled here, never written out whole, so the
  # check passes on this file too.
  LAN="10.0.0.$((77))"; LAN2="192.168.1.$((20))"; LAN3="172.16.5.$((4))"
  PUB="8.8.8.$((8))"; NEAR="1.1.1.$((10))"
}
teardown() { rm -rf "$T"; }

@test "a clean folder passes" {
  echo "talk to http://127.0.0.1:9119 or bind 0.0.0.0, see 192.0.2.10" > "$R/notes/a.md"
  run bash "$CHECK" "$R"
  [ "$status" -eq 0 ]
  [[ "$output" == *"no machine-specific addresses found"* ]]
}

@test "a private LAN address is reported with file and line, and fails" {
  printf 'first line\nbase_url: http://%s:11434/v1\n' "$LAN" > "$R/notes/a.md"
  run bash "$CHECK" "$R"
  [ "$status" -eq 1 ]
  [[ "$output" == *"notes/a.md:2: ${LAN}"* ]]
}

@test "public and other private ranges are reported too, several per line" {
  echo "from ${LAN2} to ${LAN3} via ${PUB}" > "$R/a.txt"
  run bash "$CHECK" "$R"
  [ "$status" -eq 1 ]
  [[ "$output" == *"${LAN2}"* && "$output" == *"${LAN3}"* && "$output" == *"${PUB}"* ]]
}

@test "loopback, 0.0.0.0 and the documentation ranges are always allowed" {
  printf '127.0.0.1\n127.0.0.53\n0.0.0.0\n192.0.2.1\n198.51.100.7\n203.0.113.250\n' > "$R/a.txt"
  run bash "$CHECK" "$R"
  [ "$status" -eq 0 ]
}

@test "the allowlist admits exact entries only, comments and spacing ignored" {
  printf '1.1.1.1   # public resolver\n# %s is commented out, so not allowed\n' "$LAN" > "$ALLOWFILE"
  echo "nameserver 1.1.1.1" > "$R/a.txt"
  run bash "$CHECK" "$R"
  [ "$status" -eq 0 ]
  echo "nameserver ${NEAR} and ${LAN}" > "$R/a.txt"
  run bash "$CHECK" "$R"
  [ "$status" -eq 1 ]
  [[ "$output" == *"${NEAR}"* && "$output" == *"${LAN}"* ]]
}

@test "three-part versions and longer dotted numbers are not mistaken for addresses" {
  printf 'codex 0.147.0\ndocker 29.7.2\nserial 1.2.3.4.5\n' > "$R/a.txt"
  run bash "$CHECK" "$R"
  [ "$status" -eq 0 ]
}

@test "in a git repository, tracked and new files are scanned, ignored ones are not" {
  ( cd "$R" && git init -q && git config user.email t@example.com && git config user.name T
    echo "clean" > tracked.md && git add tracked.md && git commit -q -m init
    echo "scratch.txt" > .gitignore
    echo "$LAN" > scratch.txt )
  run bash "$CHECK" "$R"
  [ "$status" -eq 0 ]                                   # ignored file: not scanned
  echo "$LAN" > "$R/new-note.md"                        # new, not yet added
  run bash "$CHECK" "$R"
  [ "$status" -eq 1 ]
  [[ "$output" == *"new-note.md:1: ${LAN}"* ]]
}

@test "the LICENSE file and binary files are skipped" {
  echo "${LAN}" > "$R/LICENSE"
  printf '%s\0\1\2' "$LAN" > "$R/blob.bin"
  run bash "$CHECK" "$R"
  [ "$status" -eq 0 ]
}

@test "the shipped allowlist holds only well-formed entries with a reason" {
  local f; f="$(dirname "$CHECK")/address-allowlist.txt"
  [ -f "$f" ]
  if grep -vE '^#|^[[:space:]]*$' "$f" | grep -qvE '^[0-9]{1,3}(\.[0-9]{1,3}){3}[[:space:]]+#[[:space:]]*[^[:space:]]'; then return 1; fi
  # a private-range address in the allowlist is almost certainly someone's machine
  if grep -vE '^#' "$f" | grep -qE '^(10\.0\.|192\.168\.|172\.(1[6-9]|2[0-9]|3[01])\.)'; then return 1; fi
}

@test "a folder that does not exist is a usage error" {
  run bash "$CHECK" "$T/nope"
  [ "$status" -eq 2 ]
}
