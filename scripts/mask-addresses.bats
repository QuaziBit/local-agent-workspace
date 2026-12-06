#!/usr/bin/env bats
#
# mask-addresses.bats — tests for mask-addresses.sh
#
# Run from the scripts folder:  bats mask-addresses.bats
# Every test works in a throwaway repository; the real one is never
# touched. Sample addresses are assembled at run time so this file
# passes check-addresses.sh itself.

MASK="$(cd "$(dirname "$BATS_TEST_FILENAME")" && pwd)/mask-addresses.sh"

setup() {
  T="$(mktemp -d)"
  export HOME="$T/home"; mkdir -p "$HOME"
  R="$T/repo"; mkdir -p "$R/notes" "$R/scripts/config_example"
  export ADDRESS_ALLOWLIST="$T/allow.txt"; printf '1.1.1.1  # resolver\n' > "$ADDRESS_ALLOWLIST"
  LAN="10.0.0.$((77))"; LAN2="192.168.137.$((1))"; PUB="8.8.8.$((8))"
  ( cd "$R" && git init -q && git config user.email t@example.com && git config user.name T
    echo "clean" > README.md && git add README.md && git commit -q -m init
    git remote add origin https://example.com/you/repo.git )
  printf 'desktop at %s, see http://%s:11434/v1\nresolver 1.1.1.1 and local 127.0.0.1\n' "$LAN" "$LAN" > "$R/notes/a.md"
}
teardown() { rm -rf "$T"; }
tree_sum() { ( cd "$R" && find . -type f -not -path './.git/*' -print0 | sort -z | xargs -0 sha256sum | sha256sum ); }

@test "without --apply it lists what would change and writes nothing" {
  local before; before="$(tree_sum)"
  run bash "$MASK" "$R"
  [ "$status" -eq 0 ]
  [[ "$output" == *"would mask   notes/a.md: ${LAN} -> <desktop-ip> (1 line(s))"* ]]
  [[ "$output" == *"Nothing was changed; add --apply to do it."* ]]
  [ "$(tree_sum)" = "$before" ]
}

@test "--apply replaces every occurrence, leaves allowed addresses alone, and the check then passes" {
  run bash "$MASK" --apply "$R"
  [ "$status" -eq 0 ]
  [ "$(cat "$R/notes/a.md")" = "$(printf 'desktop at <desktop-ip>, see http://<desktop-ip>:11434/v1\nresolver 1.1.1.1 and local 127.0.0.1')" ]
  [[ "$output" == *"no machine-specific addresses found"* ]]
}

@test "new files that are not added yet are masked too; ignored files are left alone" {
  echo "private.txt" > "$R/.gitignore"
  echo "$LAN" > "$R/private.txt"
  echo "new note about $LAN" > "$R/notes/new.md"
  run bash "$MASK" --apply "$R"
  [ "$status" -eq 0 ]
  [ "$(cat "$R/notes/new.md")" = "new note about <desktop-ip>" ]
  [ "$(cat "$R/private.txt")" = "$LAN" ]
}

@test "private-range addresses become <desktop-ip>, others <ip-address>, and a named one gets its own placeholder" {
  printf 'a %s b %s c %s\n' "$LAN" "$LAN2" "$PUB" > "$R/notes/b.md"
  run bash "$MASK" --apply "$R" "$LAN2=<hotspot-ip>"
  [ "$status" -eq 0 ]
  [ "$(cat "$R/notes/b.md")" = "a <desktop-ip> b <hotspot-ip> c <ip-address>" ]
}

@test "a longer address that merely starts with a masked one is not cut in half" {
  printf '%s and %s5 and x%sx\n' "$LAN" "$LAN" "$LAN" > "$R/notes/c.md"       # .77, .775, x….77x
  run bash "$MASK" --apply "$R"
  [ "$(cat "$R/notes/c.md")" = "<desktop-ip> and <desktop-ip> and x<desktop-ip>x" ] || \
  [ "$(cat "$R/notes/c.md")" = "<desktop-ip> and ${LAN}5 and x<desktop-ip>x" ]
  # whichever way .775 was classified, no half-address may remain
  if grep -q '<desktop-ip>5' "$R/notes/c.md"; then return 1; fi
}

@test "addresses next to each other on one line are all replaced" {
  printf '%s,%s;%s\n' "$LAN" "$LAN" "$LAN" > "$R/notes/d.md"
  run bash "$MASK" --apply "$R"
  [ "$(cat "$R/notes/d.md")" = "<desktop-ip>,<desktop-ip>;<desktop-ip>" ]
}

@test "a real password_hash in a YAML file is replaced; a placeholder one is left as it is" {
  printf 'dashboard:\n  basic_auth:\n    username: admin\n    password_hash: "$2b$12$abcdefghijklmnopqrstuv"\n' > "$R/scripts/config_example/config.yaml"
  printf 'dashboard:\n    password_hash: "<paste the hash printed by: run.sh dashboard_auth>"\n' > "$R/scripts/config_example/ok.yaml"
  local ok_before; ok_before="$(sha256sum "$R/scripts/config_example/ok.yaml")"
  run bash "$MASK" "$R"
  [[ "$output" == *"would mask   scripts/config_example/config.yaml: password_hash"* ]]
  [[ "$output" != *"ok.yaml"* ]]
  run bash "$MASK" --apply "$R"
  [ "$status" -eq 0 ]
  grep -qF '    password_hash: "<paste the hash printed by: run.sh dashboard_auth>"' "$R/scripts/config_example/config.yaml"
  if grep -q 'abcdefghijklmnop' "$R/scripts/config_example/config.yaml"; then return 1; fi
  grep -q 'username: admin' "$R/scripts/config_example/config.yaml"
  [ "$(sha256sum "$R/scripts/config_example/ok.yaml")" = "$ok_before" ]
}

@test "Windows line endings are kept" {
  printf 'host %s\r\nsecond line\r\n' "$LAN" > "$R/notes/crlf.md"
  printf 'x:\r\n  password_hash: "realhash123"\r\n  next: 1\r\n' > "$R/notes/crlf.yaml"
  run bash "$MASK" --apply "$R"
  [ "$(od -c "$R/notes/crlf.md" | grep -c '\\r')" -ge 1 ]
  [ "$(tr -cd '\r' < "$R/notes/crlf.md" | wc -c)" -eq 2 ]
  [ "$(tr -cd '\r' < "$R/notes/crlf.yaml" | wc -c)" -eq 3 ]
  grep -q 'host <desktop-ip>' "$R/notes/crlf.md"
  if grep -q 'realhash123' "$R/notes/crlf.yaml"; then return 1; fi
}

@test "running it twice changes nothing the second time" {
  bash "$MASK" --apply "$R" >/dev/null
  local after; after="$(tree_sum)"
  run bash "$MASK" --apply "$R"
  [ "$status" -eq 0 ]
  [[ "$output" == *"Nothing to mask."* ]]
  [ "$(tree_sum)" = "$after" ]
}

@test "--apply refuses a repository with no remote (the private copy), unless --force" {
  ( cd "$R" && git remote remove origin )
  local before; before="$(tree_sum)"
  run bash "$MASK" --apply "$R"
  [ "$status" -eq 1 ]
  [[ "$output" == *"REFUSING --apply: this repository has no remote"* ]]
  [ "$(tree_sum)" = "$before" ]
  run bash "$MASK" "$R"                                  # looking is always allowed
  [ "$status" -eq 0 ]
  run bash "$MASK" --apply --force "$R"
  [ "$status" -eq 0 ]
  grep -q '<desktop-ip>' "$R/notes/a.md"
}

@test "--apply refuses a folder that is not a git repository" {
  mkdir -p "$T/plain"; echo "$LAN" > "$T/plain/a.txt"
  run bash "$MASK" --apply "$T/plain"
  [ "$status" -eq 1 ]
  [[ "$output" == *"not a git repository"* ]]
  [ "$(cat "$T/plain/a.txt")" = "$LAN" ]
}

@test "bad arguments are refused before anything is read or written" {
  local a
  for a in "--nope" "notanaddress=<x>" "$LAN="; do
    run bash "$MASK" --apply "$R" "$a"
    [ "$status" -eq 2 ]
  done
  grep -q "$LAN" "$R/notes/a.md"
}

@test "nothing in the folder but the files is changed: no commit, no staging" {
  local head; head="$(git -C "$R" rev-parse HEAD)"
  bash "$MASK" --apply "$R" >/dev/null
  [ "$(git -C "$R" rev-parse HEAD)" = "$head" ]
  [ -z "$(git -C "$R" diff --cached --name-only)" ]
}
