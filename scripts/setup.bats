#!/usr/bin/env bats
#
# setup.bats — tests for setup.sh
#
# Tests the SCRIPT's behavior in isolation. This is a different
# concern from health_check.sh, which tests whether a REAL
# environment came out right — run this when setup.sh itself
# changes, run health_check.sh anytime to check the live setup.
#
# Requires bats-core:
#   sudo apt install bats                # Ubuntu 24.04+, simplest
# or, if that package is missing/outdated:
#   git clone https://github.com/bats-core/bats-core.git
#   cd bats-core && sudo ./install.sh /usr/local
#
# Run from the same directory as setup.sh:
#   bats setup.bats
#
# Each test runs setup.sh against an isolated temp $HOME — nothing
# here touches your real ~/workspace or ~/.secrets.

SETUP_SCRIPT="$(cd "$(dirname "$BATS_TEST_FILENAME")" && pwd)/setup.sh"

setup() {
  TEST_HOME="$(mktemp -d)"
  export HOME="$TEST_HOME"
  # a stray INIT_WORKSPACE_ROOT in the caller's shell would silently
  # relocate every test below — start each from the default root
  unset INIT_WORKSPACE_ROOT
  # setup.sh now requires a configured git identity (see its Phase 0
  # preflight) — set one scoped entirely to this fake $HOME, never
  # touching the real global git config.
  git config --global user.email "test@example.com"
  git config --global user.name "Bats Test"
}

teardown() {
  rm -rf "$TEST_HOME"
}

run_setup() {
  run bash "$SETUP_SCRIPT"
}

# ── Basic completion ─────────────────────────────────────────────

@test "script exits 0 on a clean run" {
  run_setup
  [ "$status" -eq 0 ]
}

@test "creates all top-level workspace directories" {
  run_setup
  for d in projects vault ai infrastructure models backups archives; do
    [ -d "$HOME/workspace/$d" ]
  done
}

@test "creates all vault subfolders" {
  run_setup
  for d in agent_inbox programming security research ideas projects personal archive; do
    [ -d "$HOME/workspace/vault/$d" ]
  done
}

@test "creates all four compose profiles" {
  run_setup
  for f in dev docs review sandbox; do
    [ -f "$HOME/workspace/infrastructure/compose/$f.yaml" ]
  done
}

# ── The properties that actually matter — mount differences ──────
# These are the exact distinctions architecture.md's Container
# Profiles table specifies. If a future edit to setup.sh accidentally
# weakens one, these should catch it.

@test "dev.yaml mounts vault subfolders read-only and agent_inbox read-write" {
  run_setup
  grep -q 'VAULT_DIR}/programming:/vault/programming:ro' "$HOME/workspace/infrastructure/compose/dev.yaml"
  grep -q 'VAULT_DIR}/agent_inbox:/vault/agent_inbox' "$HOME/workspace/infrastructure/compose/dev.yaml"
}

@test "review.yaml mounts workspace read-only and runs fully offline" {
  run_setup
  grep -q '/workspace:ro' "$HOME/workspace/infrastructure/compose/review.yaml"
  grep -q 'network_mode: "none"' "$HOME/workspace/infrastructure/compose/review.yaml"
}

@test "sandbox.yaml does not mount the vault at all" {
  run_setup
  ! grep -q 'VAULT_DIR' "$HOME/workspace/infrastructure/compose/sandbox.yaml"
}

# ── ollama.yaml / hermes.yaml — structural checks ─────────────────
# Both files have now been run for real (see local_models.md), but
# these tests still only verify the script writes what was intended —
# a live Ollama/Hermes round-trip is not something bats can assert.

@test "ollama.yaml is created with the correct 64K context requirement" {
  run_setup
  [ -f "$HOME/workspace/infrastructure/compose/ollama.yaml" ]
  grep -q 'OLLAMA_CONTEXT_LENGTH=64000' "$HOME/workspace/infrastructure/compose/ollama.yaml"
}

@test "hermes.yaml uses the real official image, not a fictional custom build" {
  run_setup
  grep -q 'image: nousresearch/hermes-agent' "$HOME/workspace/infrastructure/compose/hermes.yaml"
  ! grep -q 'build:' "$HOME/workspace/infrastructure/compose/hermes.yaml"
}

@test "hermes.yaml sets PUID/PGID so vault writes are host-owned, not uid 10000" {
  run_setup
  grep -q 'PUID=1000' "$HOME/workspace/infrastructure/compose/hermes.yaml"
  grep -q 'PGID=1000' "$HOME/workspace/infrastructure/compose/hermes.yaml"
}

@test "hermes_dashboard.yaml binds loopback only and enables the dashboard" {
  run_setup
  F="$HOME/workspace/infrastructure/compose/hermes_dashboard.yaml"
  grep -q '127.0.0.1:9119:9119' "$F"
  # never a bare port mapping that would expose to the LAN
  ! grep -qE '^\s*-\s*"9119:9119"' "$F"
  grep -q 'HERMES_DASHBOARD=1' "$F"
  grep -q 'restart: unless-stopped' "$F"
}

@test "hermes_dashboard.yaml carries the same vault pattern, personal/ excluded" {
  run_setup
  F="$HOME/workspace/infrastructure/compose/hermes_dashboard.yaml"
  grep -q 'VAULT_DIR}/agent_inbox:/vault/agent_inbox' "$F"
  grep -q 'VAULT_DIR}/programming:/vault/programming:ro' "$F"
  ! grep -E '^\s*-.*personal|VAULT_DIR}:/vault' "$F"
}

@test "hermes_claude Dockerfile widens /root permissions instead of copying files out" {
  run_setup
  F="$HOME/workspace/infrastructure/docker/hermes_claude/Dockerfile"
  [ -f "$F" ]
  grep -q 'chmod 755 /root' "$F"
  grep -q 'chmod -R a+rX /root/.local' "$F"
  grep -q 'claude.ai/install.sh' "$F"
}

@test "hermes_claude.yaml mounts claude-home at the confirmed HOME path, not /root" {
  run_setup
  F="$HOME/workspace/infrastructure/compose/hermes_claude.yaml"
  grep -q 'SECRETS_DIR}/claude-home:/opt/data/home/.claude$' "$F"
  grep -q 'SECRETS_DIR}/claude-home.json:/opt/data/home/.claude.json' "$F"
  ! grep -q '/root/.claude' "$F"
}

@test "hermes_claude.yaml sets PUID/PGID and carries the vault pattern, personal/ excluded" {
  run_setup
  F="$HOME/workspace/infrastructure/compose/hermes_claude.yaml"
  grep -q 'PUID=1000' "$F"
  grep -q 'PGID=1000' "$F"
  grep -q 'VAULT_DIR}/agent_inbox:/vault/agent_inbox' "$F"
  ! grep -E '^\s*-.*personal|VAULT_DIR}:/vault' "$F"
}

@test "hermes_dashboard_with_claude.yaml builds the Claude Code image, not the plain one" {
  run_setup
  F="$HOME/workspace/infrastructure/compose/hermes_dashboard_with_claude.yaml"
  [ -f "$F" ]
  grep -q 'context: ../docker/hermes_claude' "$F"
  ! grep -q 'image: nousresearch/hermes-agent' "$F"
}

@test "hermes_dashboard_with_claude.yaml enables the dashboard, binds loopback, and mounts claude-home correctly" {
  run_setup
  F="$HOME/workspace/infrastructure/compose/hermes_dashboard_with_claude.yaml"
  grep -q 'HERMES_DASHBOARD=1' "$F"
  grep -q '127.0.0.1:9119:9119' "$F"
  ! grep -qE '^\s*-\s*"9119:9119"' "$F"
  grep -q 'SECRETS_DIR}/claude-home:/opt/data/home/.claude$' "$F"
  ! grep -q '/root/.claude' "$F"
}

@test "no Hermes profile hard-depends on the local ollama service (config.yaml may point remote)" {
  run_setup
  for f in hermes hermes_claude hermes_dashboard hermes_dashboard_with_claude; do
    ! grep -q 'depends_on:' "$HOME/workspace/infrastructure/compose/$f.yaml"
  done
}

@test "hermes.yaml mounts the vault per-subfolder with personal/ excluded" {
  run_setup
  for sub in agent_inbox programming security research ideas projects archive; do
    grep -q "VAULT_DIR}/$sub:/vault/$sub" "$HOME/workspace/infrastructure/compose/hermes.yaml"
  done
  # personal/ must never appear as a mount, and neither may the
  # whole-vault mount that would include it (ADR 0010)
  ! grep -E '^\s*-.*personal|VAULT_DIR}:/vault' "$HOME/workspace/infrastructure/compose/hermes.yaml"
}

@test "hermes-home secrets directory is created with correct permissions" {
  run_setup
  [ -d "$HOME/.secrets/hermes-home" ]
  [ "$(stat -c %a "$HOME/.secrets/hermes-home")" = "700" ]
}

# ── Codex credential persistence — the cli_auth_credentials_store fix ──
# Debugged for real across two sessions: Codex's "auto" default routed
# the credential to a store that died with the container, so auth.json
# never appeared on the mounted path and every recreate re-prompted
# for login. Forcing "file" BEFORE first login is what fixed it.

@test "codex-home config.toml forces file-based credential storage" {
  run_setup
  [ -d "$HOME/.secrets/codex-home" ]
  [ "$(stat -c %a "$HOME/.secrets/codex-home")" = "700" ]
  grep -q 'cli_auth_credentials_store = "file"' "$HOME/.secrets/codex-home/config.toml"
}

@test "re-running setup does not clobber a user-customized codex config.toml" {
  run_setup
  printf 'cli_auth_credentials_store = "file"\nmodel = "user-choice"\n' \
    > "$HOME/.secrets/codex-home/config.toml"
  run_setup
  grep -q 'user-choice' "$HOME/.secrets/codex-home/config.toml"
}

@test "every profile bind-mounts codex-home at /home/ubuntu/.codex" {
  run_setup
  for f in dev docs review sandbox; do
    grep -q 'SECRETS_DIR}/codex-home:/home/ubuntu/.codex' \
      "$HOME/workspace/infrastructure/compose/$f.yaml"
  done
}

@test "agent Dockerfile creates a non-root user at UID/GID 1000" {
  run_setup
  grep -q 'ARG UID=1000' "$HOME/workspace/infrastructure/docker/agent/Dockerfile"
  grep -q 'ARG GID=1000' "$HOME/workspace/infrastructure/docker/agent/Dockerfile"
  grep -q '^USER ubuntu' "$HOME/workspace/infrastructure/docker/agent/Dockerfile"
}

@test "ai/ is a symlink into infrastructure/ai, not an orphaned directory" {
  run_setup
  [ -L "$HOME/workspace/ai" ]
  [ "$(readlink -f "$HOME/workspace/ai")" = "$(readlink -f "$HOME/workspace/infrastructure/ai")" ]
}

@test "ai/ content is actually committed via the infrastructure repo" {
  run_setup
  git -C "$HOME/workspace/infrastructure" log --all --oneline -- ai/me.md | grep -q .
}

@test "dev.yaml never mounts vault/personal" {
  run_setup
  ! grep -E '^\s*-.*personal|VAULT_DIR}:/vault:ro' "$HOME/workspace/infrastructure/compose/dev.yaml"
}

@test "docs.yaml never mounts vault/personal" {
  run_setup
  ! grep -E '^\s*-.*personal|VAULT_DIR}:/vault:ro' "$HOME/workspace/infrastructure/compose/docs.yaml"
}

@test "review.yaml never mounts vault/personal" {
  run_setup
  ! grep -E '^\s*-.*personal|VAULT_DIR}:/vault:ro' "$HOME/workspace/infrastructure/compose/review.yaml"
}

@test "dev.yaml mounts every curated vault subfolder except personal" {
  run_setup
  for sub in programming security research ideas projects archive; do
    grep -q "VAULT_DIR}/$sub:/vault/$sub:ro" "$HOME/workspace/infrastructure/compose/dev.yaml"
  done
}

@test "agent Dockerfile installs Claude Code" {
  run_setup
  grep -q 'claude.ai/install.sh' "$HOME/workspace/infrastructure/docker/agent/Dockerfile"
}

@test "agent Dockerfile installs Codex CLI with the correct scoped package name" {
  run_setup
  grep -q 'npm install -g @openai/codex' "$HOME/workspace/infrastructure/docker/agent/Dockerfile"
  # the unscoped "codex" package is an unrelated project — guard
  # against ever accidentally installing it instead
  ! grep -qE 'npm install -g codex($|\s)' "$HOME/workspace/infrastructure/docker/agent/Dockerfile"
}

@test "Codex install happens before the USER switch (needs root for global npm)" {
  run_setup
  dockerfile="$HOME/workspace/infrastructure/docker/agent/Dockerfile"
  codex_line=$(grep -n 'npm install -g @openai/codex' "$dockerfile" | cut -d: -f1)
  user_line=$(grep -n '^USER ubuntu' "$dockerfile" | cut -d: -f1)
  [ "$codex_line" -lt "$user_line" ]
}

@test "default AGENTS.md restricts scope to /workspace" {
  run_setup
  grep -q 'only within `/workspace`' "$HOME/workspace/infrastructure/templates/AGENTS.md"
}

# ── Git state ──────────────────────────────────────────────────────

@test "vault is initialized as a git repo with a commit" {
  run_setup
  git -C "$HOME/workspace/vault" rev-parse --is-inside-work-tree
  git -C "$HOME/workspace/vault" log -1
}

@test "infrastructure is initialized as a git repo with a commit" {
  run_setup
  git -C "$HOME/workspace/infrastructure" rev-parse --is-inside-work-tree
  git -C "$HOME/workspace/infrastructure" log -1
}

# ── Security invariants ────────────────────────────────────────────

@test "~/.secrets is created with mode 700" {
  run_setup
  [ -d "$HOME/.secrets" ]
  mode=$(stat -c %a "$HOME/.secrets")
  [ "$mode" = "700" ]
}

@test "vault/personal contains nothing but .gitkeep" {
  run_setup
  files=$(find "$HOME/workspace/vault/personal" -type f)
  [ "$files" = "$HOME/workspace/vault/personal/.gitkeep" ]
}

@test "orientation layer scaffolds exist and are not pre-filled with real content" {
  run_setup
  for f in ai/me.md ai/workspace_map.md vault/skill_map.md vault/current_context.md; do
    [ -f "$HOME/workspace/$f" ]
  done
  # me.md should still be the scaffold, not a real bio. Check for the
  # known placeholder marker rather than parsing a multi-line HTML
  # comment line-by-line, which breaks on continuation lines.
  grep -q "Engineering brief" "$HOME/workspace/ai/me.md"
}

@test "health_check.sh reports zero failures after a clean run" {
  run_setup
  run bash "$HOME/workspace/infrastructure/scripts/health_check.sh"
  [[ "$output" =~ "0 failed" ]]
}

# ── Idempotency — the property the whole script is designed around ─

@test "running twice does not fail" {
  run_setup
  [ "$status" -eq 0 ]
  run_setup
  [ "$status" -eq 0 ]
}

@test "a hand-edited file survives a second run" {
  run_setup
  echo "# hand-edited by a human" >> "$HOME/workspace/infrastructure/workspace.env"
  run_setup
  grep -q "hand-edited by a human" "$HOME/workspace/infrastructure/workspace.env"
}

@test "running twice does not create duplicate vault commits" {
  run_setup
  first_count=$(git -C "$HOME/workspace/vault" rev-list --count HEAD)
  run_setup
  second_count=$(git -C "$HOME/workspace/vault" rev-list --count HEAD)
  [ "$first_count" -eq "$second_count" ]
}

@test "all four profiles bind-mount both required Claude Code credential paths" {
  run_setup
  for f in dev docs review sandbox; do
    DF="$HOME/workspace/infrastructure/compose/$f.yaml"
    grep -q 'SECRETS_DIR}/claude-home:/home/ubuntu/.claude$' "$DF"
    grep -q 'SECRETS_DIR}/claude-home.json:/home/ubuntu/.claude.json' "$DF"
    # the old named-volume approach should not have crept back in
    ! grep -q 'claude-credentials' "$DF"
  done
}

@test "bootstrap creates both host-side Claude Code credential paths with correct permissions" {
  run_setup
  [ -d "$HOME/.secrets/claude-home" ]
  [ -f "$HOME/.secrets/claude-home.json" ]
  [ "$(stat -c %a "$HOME/.secrets/claude-home")" = "700" ]
  [ "$(stat -c %a "$HOME/.secrets/claude-home.json")" = "600" ]
}

@test "claude-home.json is seeded with valid JSON, not left genuinely empty" {
  run_setup
  # A touch'd 0-byte file causes Claude Code's very first launch to
  # fail with "configuration file is corrupted: JSON Parse error:
  # Unexpected EOF" — reproduced on a real bootstrap, not a guess.
  # File must be non-empty AND parse as valid JSON.
  [ -s "$HOME/.secrets/claude-home.json" ]
  python3 -c "import json; json.load(open('$HOME/.secrets/claude-home.json'))"
}

@test "re-running setup does not wipe an existing Claude Code login" {
  run_setup
  # realistic content, not just any string — this exact scenario
  # (echo '{}' unconditionally overwriting on re-run) was a real
  # regression caught during manual verification, not a hypothetical
  echo '{"claudeAiOauth":{"subscriptionType":"max"}}' > "$HOME/.secrets/claude-home.json"
  run_setup
  grep -q "claudeAiOauth" "$HOME/.secrets/claude-home.json"
}

# ── Docker-dependent — skipped if Docker isn't available here ─────

@test "compose files contain no YAML syntax errors" {
  if ! command -v docker >/dev/null 2>&1 || ! docker info >/dev/null 2>&1; then
    skip "Docker not available in this test environment"
  fi
  run_setup
  for f in dev docs review sandbox; do
    run docker compose -f "$HOME/workspace/infrastructure/compose/$f.yaml" config --quiet
    # \${PROJECT} being unset is expected and non-fatal at bootstrap
    # time; an actual YAML parse error is not.
    [[ ! "$output" =~ "yaml:" ]]
  done
}

# ── --verify mode ─────────────────────────────────────────────────
# The drift check: create_file_if_missing never updates an existing
# file, so a live file and its embedded copy can diverge silently.
# --verify regenerates every embedded file into a temp mirror, diffs
# against the live tree, and exits non-zero on any drift — writing
# nothing. Each behavior below was also exercised manually against a
# real sandboxed bootstrap before these tests were written.

@test "--verify exits 0 immediately after a clean bootstrap" {
  run_setup
  run bash "$SETUP_SCRIPT" --verify
  [ "$status" -eq 0 ]
  [[ "$output" == *"0 drifted or missing"* ]]
}

@test "--verify detects a hand-edited live file and exits non-zero" {
  run_setup
  echo "# local tweak" >> "$HOME/workspace/infrastructure/compose/dev.yaml"
  run bash "$SETUP_SCRIPT" --verify
  [ "$status" -ne 0 ]
  [[ "$output" == *"DRIFT:"*"dev.yaml"* ]]
}

@test "--verify detects a deleted live file and exits non-zero" {
  run_setup
  rm "$HOME/workspace/infrastructure/compose/hermes_claude.yaml"
  run bash "$SETUP_SCRIPT" --verify
  [ "$status" -ne 0 ]
  [[ "$output" == *"MISSING:"*"hermes_claude.yaml"* ]]
}

@test "--verify ignores content edits to human-filled scaffolds" {
  run_setup
  echo "My goals: ship things" >> "$HOME/workspace/ai/me.md"
  echo "Priority this week: codex delegation" >> "$HOME/workspace/vault/current_context.md"
  run bash "$SETUP_SCRIPT" --verify
  [ "$status" -eq 0 ]
}

@test "--verify still notices a scaffold that is missing entirely" {
  run_setup
  rm "$HOME/workspace/vault/current_context.md"
  run bash "$SETUP_SCRIPT" --verify
  [ "$status" -ne 0 ]
  [[ "$output" == *"MISSING:"*"current_context.md"* ]]
}

@test "--verify on a clean HOME writes nothing at all" {
  # Every file reports MISSING (non-zero exit is correct), but the
  # contract under test is: no workspace, no secrets, no side effects.
  run bash "$SETUP_SCRIPT" --verify
  [ "$status" -ne 0 ]
  [ ! -e "$HOME/workspace" ]
  [ ! -e "$HOME/.secrets" ]
}

@test "--verify works without docker or a git identity (skips preflight)" {
  run_setup
  git config --global --unset user.email
  git config --global --unset user.name
  run bash "$SETUP_SCRIPT" --verify
  [ "$status" -eq 0 ]
}

@test "unknown flags are rejected with usage, not silently bootstrapped" {
  run bash "$SETUP_SCRIPT" --frobnicate
  [ "$status" -eq 2 ]
  [ ! -e "$HOME/workspace" ]
}

@test "gitignores exist after bootstrap despite moving out of the git-init guard" {
  run_setup
  [ -f "$HOME/workspace/infrastructure/.gitignore" ]
  [ -f "$HOME/workspace/vault/.gitignore" ]
  grep -q 'workspace.env' "$HOME/workspace/infrastructure/.gitignore"
}

# ── Codex delegation (confirmed working) ─────────────────

@test "hermes_codex Dockerfile uses the static musl binary, not npm/root-widening" {
  run_setup
  local f="$HOME/workspace/infrastructure/docker/hermes_codex/Dockerfile"
  [ -f "$f" ]
  grep -q "codex-x86_64-unknown-linux-musl" "$f"
  grep -q "codex --version" "$f"
  ! grep -q "chmod -R a+rX /root" "$f"
}

@test "hermes_codex.yaml mounts codex-home at the confirmed HOME path" {
  run_setup
  local f="$HOME/workspace/infrastructure/compose/hermes_codex.yaml"
  [ -f "$f" ]
  grep -q "codex-home:/opt/data/home/.codex" "$f"
}

@test "hermes_codex.yaml sets PUID/PGID and carries the vault pattern, personal/ excluded" {
  run_setup
  local f="$HOME/workspace/infrastructure/compose/hermes_codex.yaml"
  grep -q "PUID=1000" "$f"
  grep -q "PGID=1000" "$f"
  grep -q "vault/agent_inbox" "$f"
  ! grep -q "vault/personal" "$f"
}

@test "hermes_codex build context is separate from hermes_claude's" {
  run_setup
  grep -q "context: ../docker/hermes_codex" \
    "$HOME/workspace/infrastructure/compose/hermes_codex.yaml"
  # the two Dockerfiles must not be the same file
  ! diff -q \
    "$HOME/workspace/infrastructure/docker/hermes_claude/Dockerfile" \
    "$HOME/workspace/infrastructure/docker/hermes_codex/Dockerfile" >/dev/null 2>&1
}

@test "no Codex profile hard-depends on the local ollama service" {
  run_setup
  # Match the actual YAML key (colon required), same pattern the
  # existing Hermes-profile test uses — a bare "depends_on" also
  # matches this file's own explanatory comment ("depends_on
  # deliberately removed"), which is a false positive, not a bug
  # in hermes_codex.yaml.
  ! grep -q 'depends_on:' "$HOME/workspace/infrastructure/compose/hermes_codex.yaml"
}

# ── run.sh and tasks.json (confirmed working) ────────────

@test "run.sh is embedded, executable, and passes shell syntax check" {
  run_setup
  local f="$HOME/workspace/infrastructure/scripts/run.sh"
  [ -x "$f" ]
  run bash -n "$f"
  [ "$status" -eq 0 ]
}

@test "run.sh starts ollama explicitly for ephemeral Hermes targets" {
  run_setup
  # compose run only starts the named service; depends_on was
  # deliberately removed for remote-Ollama support, so the runner
  # itself must bring ollama up first in local mode (finding #2,
  # test run).
  grep -q "ensure_ollama" "$HOME/workspace/infrastructure/scripts/run.sh"
}

@test "run.sh's drift target wraps this script's own --verify" {
  run_setup
  grep -q -- "--verify" "$HOME/workspace/infrastructure/scripts/run.sh"
}

@test "tasks.json is embedded at the workspace root, not inside infrastructure/" {
  run_setup
  [ -f "$HOME/workspace/.vscode/tasks.json" ]
  [ ! -e "$HOME/workspace/infrastructure/.vscode" ]
}

@test "tasks.json is valid JSON once comments are stripped, and every task routes through run.sh" {
  run_setup
  run python3 -c "
import json, re
raw = open('$HOME/workspace/.vscode/tasks.json').read()
stripped = re.sub(r'^\s*//.*\$', '', raw, flags=re.M)
d = json.loads(stripped)
assert all(t['command'].startswith('infrastructure/scripts/run.sh') for t in d['tasks'])
"
  [ "$status" -eq 0 ]
}

# ── Preflight guard for a root-owned leftover workspace (finding #1) ─

@test "preflight fails with a clear diagnosis when \$WORKSPACE_ROOT exists but isn't writable" {
  mkdir -p "$HOME/workspace"
  # Simulate the real-world cause (Docker auto-creating bind-mount
  # dirs as root) using a permission bit instead of actual root,
  # since the test harness itself may run privileged.
  chmod 000 "$HOME/workspace"
  run bash "$SETUP_SCRIPT"
  chmod 700 "$HOME/workspace"  # restore so bats teardown can clean up
  [ "$status" -ne 0 ]
  [[ "$output" == *"FAIL:"*"isn't writable"* ]]
  [[ "$output" == *"chown"* ]]
}

@test "preflight guard does not fire on a normal writable (or absent) workspace" {
  # No pre-existing $HOME/workspace at all — the common case.
  run bash "$SETUP_SCRIPT"
  [ "$status" -eq 0 ]
}

# ── health_check.sh coverage for the newly embedded files ───────────

@test "health_check.sh verifies hermes_codex files and run.sh/tasks.json" {
  run_setup
  run bash "$HOME/workspace/infrastructure/scripts/health_check.sh"
  [ "$status" -eq 0 ]
  [[ "$output" == *"compose/hermes_codex.yaml"* ]]
  [[ "$output" == *"docker/hermes_codex/Dockerfile"* ]]
  [[ "$output" == *"scripts/run.sh (executable)"* ]]
  [[ "$output" == *".vscode/tasks.json"* ]]
}

@test "health_check.sh also covers hermes/hermes_claude/hermes_dashboard files (gap fixed)" {
  run_setup
  run bash "$HOME/workspace/infrastructure/scripts/health_check.sh"
  [ "$status" -eq 0 ]
  [[ "$output" == *"compose/hermes.yaml"* ]]
  [[ "$output" == *"compose/hermes_claude.yaml"* ]]
  [[ "$output" == *"docker/hermes_claude/Dockerfile"* ]]
  [[ "$output" == *"compose/hermes_dashboard.yaml"* ]]
  [[ "$output" == *"compose/hermes_dashboard_with_claude.yaml"* ]]
}

@test "--verify covers all 34 embedded files after the Hermes project-mount fragments" {
  run_setup
  run bash "$SETUP_SCRIPT" --verify
  [ "$status" -eq 0 ]
  [[ "$output" == *"34 embedded files checked, 0 drifted or missing"* ]]
}


# ── hermes_dashboard_with_codex (confirmed working) ──────

@test "hermes_dashboard_with_codex.yaml builds the Codex image and enables the dashboard" {
  run_setup
  local f="$HOME/workspace/infrastructure/compose/hermes_dashboard_with_codex.yaml"
  [ -f "$f" ]
  grep -q "context: ../docker/hermes_codex" "$f"
  grep -q "HERMES_DASHBOARD=1" "$f"
  grep -q "gateway run" "$f"
}

@test "hermes_dashboard_with_codex.yaml binds loopback only and mounts codex-home correctly" {
  run_setup
  local f="$HOME/workspace/infrastructure/compose/hermes_dashboard_with_codex.yaml"
  grep -q '127.0.0.1:9119:9119' "$f"
  grep -q "codex-home:/opt/data/home/.codex" "$f"
  ! grep -q "vault/personal" "$f"
  ! grep -q 'depends_on:' "$f"
}

@test "run.sh has models and pull targets for Ollama, independent of any Hermes profile" {
  run_setup
  local f="$HOME/workspace/infrastructure/scripts/run.sh"
  grep -q "models)" "$f"
  grep -q "pull)" "$f"
  grep -q "ollama list" "$f"
  grep -q "ollama pull" "$f"
  grep -q "gemma4:e2b" "$f"
}

@test "run.sh has a dashboard_codex target with the 9119 guard" {
  run_setup
  local f="$HOME/workspace/infrastructure/scripts/run.sh"
  grep -q "dashboard_codex)" "$f"
  grep -q 'compose-hermes_dashboard_with_codex-1' "$f"
}

@test "health_check.sh verifies hermes_dashboard_with_codex.yaml" {
  run_setup
  run bash "$HOME/workspace/infrastructure/scripts/health_check.sh"
  [ "$status" -eq 0 ]
  [[ "$output" == *"compose/hermes_dashboard_with_codex.yaml"* ]]
}

# ── --secrets-only mode ──────────────────────────────────────────
# Extracted into seed_secrets(), one function called by both
# bootstrap and --secrets-only — never a second copy of this logic.

@test "--secrets-only seeds ~/.secrets without creating ~/workspace at all" {
  run bash "$SETUP_SCRIPT" --secrets-only
  [ "$status" -eq 0 ]
  [ -d "$HOME/.secrets/claude-home" ]
  [ -d "$HOME/.secrets/codex-home" ]
  [ -d "$HOME/.secrets/hermes-home" ]
  [ ! -e "$HOME/workspace" ]
}

@test "--secrets-only needs no docker and no git identity" {
  # No docker in PATH assumptions here, and git identity intentionally
  # left unset for this test — same contract as --verify.
  run bash "$SETUP_SCRIPT" --secrets-only
  [ "$status" -eq 0 ]
}

@test "--secrets-only seeds valid JSON and the file-store config, same as bootstrap" {
  run bash "$SETUP_SCRIPT" --secrets-only
  [ "$status" -eq 0 ]
  run cat "$HOME/.secrets/claude-home.json"
  [ "$output" = "{}" ]
  grep -q 'cli_auth_credentials_store = "file"' "$HOME/.secrets/codex-home/config.toml"
}

@test "--secrets-only never clobbers an existing login or custom config" {
  mkdir -p "$HOME/.secrets/claude-home" "$HOME/.secrets/codex-home"
  echo '{"real":"login"}' > "$HOME/.secrets/claude-home.json"
  echo 'cli_auth_credentials_store = "file"
extra_setting = true' > "$HOME/.secrets/codex-home/config.toml"
  run bash "$SETUP_SCRIPT" --secrets-only
  [ "$status" -eq 0 ]
  run cat "$HOME/.secrets/claude-home.json"
  [ "$output" = '{"real":"login"}' ]
  grep -q "extra_setting = true" "$HOME/.secrets/codex-home/config.toml"
}

@test "normal bootstrap still seeds secrets identically after the seed_secrets() extraction" {
  run_setup
  [ -s "$HOME/.secrets/claude-home.json" ]
  [ -s "$HOME/.secrets/codex-home/config.toml" ]
  [ -d "$HOME/.secrets/hermes-home" ]
}

# ── hermes_all — combined image, CONFIRMED WORKING ───────
# Both ephemeral and dashboard forms proven via interleaved
# delegation (claude/codex/claude again), no cross-provider
# interference, dashboard reached remotely via the native Win11 app.
# These bats tests still only check the generated FILES are
# structurally correct (bats can't itself run a live delegation call)
# — the live proof lives in features.md's Resolved entry and
# testing_plan.md §1.8/§1.8b, not here.

@test "hermes_all Dockerfile installs BOTH claude and codex" {
  run_setup
  local f="$HOME/workspace/infrastructure/docker/hermes_all/Dockerfile"
  [ -f "$f" ]
  grep -q "claude.ai/install.sh" "$f"
  grep -q "codex-x86_64-unknown-linux-musl" "$f"
  grep -q "codex --version" "$f"
  grep -q "claude --version" "$f"
}

@test "hermes_all.yaml mounts both credential sets and carries the vault pattern" {
  run_setup
  local f="$HOME/workspace/infrastructure/compose/hermes_all.yaml"
  [ -f "$f" ]
  grep -q "claude-home:/opt/data/home/.claude" "$f"
  grep -q "claude-home.json:/opt/data/home/.claude.json" "$f"
  grep -q "codex-home:/opt/data/home/.codex" "$f"
  grep -q "vault/agent_inbox" "$f"
  ! grep -q "vault/personal" "$f"
  ! grep -q 'depends_on:' "$f"
}

@test "hermes_dashboard_with_all.yaml builds the combined image and enables the dashboard" {
  run_setup
  local f="$HOME/workspace/infrastructure/compose/hermes_dashboard_with_all.yaml"
  [ -f "$f" ]
  grep -q "context: ../docker/hermes_all" "$f"
  grep -q "HERMES_DASHBOARD=1" "$f"
  grep -q '127.0.0.1:9119:9119' "$f"
  grep -q "claude-home:/opt/data/home/.claude" "$f"
  grep -q "codex-home:/opt/data/home/.codex" "$f"
}

@test "run.sh has hermes_all and dashboard_all targets, no stale UNTESTED label (both confirmed)" {
  run_setup
  local f="$HOME/workspace/infrastructure/scripts/run.sh"
  grep -q "hermes_all)" "$f"
  grep -q "dashboard_all)" "$f"
  grep -q "compose-hermes_dashboard_with_all-1" "$f"
  # Regression guard: both are proven now — if UNTESTED reappears
  # here, someone added a new unproven feature under the same name
  # without updating this test, or an old label crept back in.
  ! grep -qi "UNTESTED" "$f"
}

@test "health_check.sh verifies the hermes_all image and both new compose files" {
  run_setup
  run bash "$HOME/workspace/infrastructure/scripts/health_check.sh"
  [ "$status" -eq 0 ]
  [[ "$output" == *"compose/hermes_all.yaml"* ]]
  [[ "$output" == *"docker/hermes_all/Dockerfile"* ]]
  [[ "$output" == *"compose/hermes_dashboard_with_all.yaml"* ]]
}

@test "hermes_all build context is separate from both single-provider contexts" {
  run_setup
  ! diff -q \
    "$HOME/workspace/infrastructure/docker/hermes_all/Dockerfile" \
    "$HOME/workspace/infrastructure/docker/hermes_claude/Dockerfile" >/dev/null 2>&1
  ! diff -q \
    "$HOME/workspace/infrastructure/docker/hermes_all/Dockerfile" \
    "$HOME/workspace/infrastructure/docker/hermes_codex/Dockerfile" >/dev/null 2>&1
}

@test "ensure_model auto-pulls in local mode and is fully skipped under --remote-ollama" {
  run_setup
  local f="$HOME/workspace/infrastructure/scripts/run.sh"
  grep -q "^ensure_model()" "$f"
  grep -q "ensure_model" "$f"  # wired into ensure_ollama and all 4 dashboards
  grep -c "ensure_model" "$f" | grep -qv "^0$"
}

@test "dashboard_auth generates a config block via env-var password (no shell/python injection risk)" {
  run_setup
  local f="$HOME/workspace/infrastructure/scripts/run.sh"
  grep -q "dashboard_auth)" "$f"
  grep -q "DA_PASS" "$f"
  grep -q "hash_password" "$f"
  # password must NOT be spliced directly into the python source string
  ! grep -q "hash_password('\$da_pass')" "$f"
}

@test "dashboard_auth requires both username and password" {
  run_setup
  printf "\nsomepass\n" > /tmp/da_input_$$
  run bash "$HOME/workspace/infrastructure/scripts/run.sh" dashboard_auth < /tmp/da_input_$$
  rm -f /tmp/da_input_$$
  [ "$status" -ne 0 ]
  [[ "$output" == *"Both required"* ]]
}

@test "run.sh has an ollama_down target, separate from the dashboard-only down" {
  run_setup
  local f="$HOME/workspace/infrastructure/scripts/run.sh"
  grep -q "ollama_down)" "$f"
  grep -q "compose-ollama-1" "$f"
}

@test "docker_clean requires confirmation and prunes containers/images/builder/network" {
  run_setup
  local f="$HOME/workspace/infrastructure/scripts/run.sh"
  # NOTE: originally checked for a blanket "Proceed?" prompt (removed
  # at the per-category rewrite) and later a bare "image prune -a -f"
  # call (removed at the per-item rewrite, which loops `docker rmi`
  # over the filtered unused list instead — same end result for
  # 'all', but selectable per item). Both breaks went uncaught for a
  # while since nothing here ran the real bats binary until this
  # session built a way to actually execute the suite. Fixed to
  # match current reality both times.
  grep -q "docker_clean)" "$f"
  grep -q "container prune -f" "$f"
  grep -q "docker rmi" "$f"
  grep -q "builder prune -a -f" "$f"
  grep -q "network prune -f" "$f"
  local block; block=$(sed -n '/^    docker_clean)/,/^    ;;$/p' "$f")
  echo "$block" | grep -q 'read -r -p "Remove'
}


# ── Docker backend migration (Desktop <-> native docker-ce) ─────────
# The migration itself (apt installs, systemd, GPU toolkit) is real-OS
# behavior and stays a dated verified-on-hardware note, same as the
# GPU-passthrough comment in ollama.yaml. What IS testable, in the
# suite's usual style: the script's embedding, its detection logic
# (via a mocked PATH), its refusal gate, and the reversibility
# guarantee that --revert never uninstalls anything.

MIGRATE_SCRIPT_REL="workspace/infrastructure/scripts/migrate_docker_backend.sh"

make_fake_docker() {
  # $1 = "desktop" or "native" — builds a PATH dir whose docker
  # resolves to a Desktop-shim-style path or a plain native path.
  local flavor="$1" bin="$TEST_HOME/fakebin"
  mkdir -p "$bin"
  if [ "$flavor" = "desktop" ]; then
    local shim="$TEST_HOME/mnt/wsl/docker-desktop/cli-tools/usr/bin"
    mkdir -p "$shim"
    printf '#!/bin/sh\ntrue\n' > "$shim/docker"
    chmod +x "$shim/docker"
    ln -sf "$shim/docker" "$bin/docker"
  else
    printf '#!/bin/sh\ntrue\n' > "$bin/docker"
    chmod +x "$bin/docker"
  fi
  echo "$bin"
}

@test "migrate_docker_backend.sh is embedded, executable, and passes shell syntax check" {
  run_setup
  local f="$HOME/$MIGRATE_SCRIPT_REL"
  [ -x "$f" ]
  run bash -n "$f"
  [ "$status" -eq 0 ]
}

@test "run.sh has docker_status/docker_migrate/docker_revert targets routing to the migration script" {
  run_setup
  local f="$HOME/workspace/infrastructure/scripts/run.sh"
  grep -q 'docker_status)' "$f"
  grep -q 'docker_migrate)' "$f"
  grep -q 'docker_revert)' "$f"
  grep -q 'migrate_docker_backend.sh" --check' "$f"
  grep -q 'migrate_docker_backend.sh" --migrate' "$f"
  grep -q 'migrate_docker_backend.sh" --revert' "$f"
}

@test "tasks.json has all three Docker backend tasks routing through run.sh" {
  run_setup
  local f="$HOME/workspace/.vscode/tasks.json"
  grep -q 'run.sh docker_status' "$f"
  grep -q 'run.sh docker_migrate' "$f"
  grep -q 'run.sh docker_revert' "$f"
}

@test "migration script --check detects a Docker Desktop CLI shim (mocked PATH)" {
  run_setup
  local bin; bin="$(make_fake_docker desktop)"
  PATH="$bin:$PATH" run bash "$HOME/$MIGRATE_SCRIPT_REL" --check
  [ "$status" -eq 0 ]
  [[ "$output" == *"Docker Desktop shim"* ]]
}

@test "migration script --check detects a native docker binary (mocked PATH)" {
  run_setup
  local bin; bin="$(make_fake_docker native)"
  PATH="$bin:$PATH" run bash "$HOME/$MIGRATE_SCRIPT_REL" --check
  [ "$status" -eq 0 ]
  [[ "$output" == *"native docker-ce"* ]]
}

@test "--migrate refuses while docker still resolves to the Desktop shim (mocked PATH)" {
  run_setup
  local bin; bin="$(make_fake_docker desktop)"
  PATH="$bin:$PATH" run bash "$HOME/$MIGRATE_SCRIPT_REL" --migrate
  [ "$status" -ne 0 ]
  [[ "$output" == *"WSL integration"* ]]
}

@test "--revert never uninstalls docker-ce (reversibility is a hard constraint)" {
  run_setup
  # Static guarantee: the script contains no package-removal commands
  # at all — revert only stops/disables the native service.
  run grep -En "apt(-get)? +(remove|purge|autoremove)" "$HOME/$MIGRATE_SCRIPT_REL"
  [ "$status" -ne 0 ]
}

@test "health_check.sh verifies migrate_docker_backend.sh" {
  run_setup
  run bash "$HOME/workspace/infrastructure/scripts/health_check.sh"
  [ "$status" -eq 0 ]
  [[ "$output" == *"scripts/migrate_docker_backend.sh (executable)"* ]]
}


# ── One-click bootstrap / test / check_all (run.sh + VS Code tasks) ─

@test "run.sh has bootstrap/test/check_all targets" {
  run_setup
  local f="$HOME/workspace/infrastructure/scripts/run.sh"
  grep -q 'bootstrap)' "$f"
  grep -q 'test)' "$f"
  grep -q 'check_all)' "$f"
  grep -q 'bats setup.bats' "$f"
}

@test "check_all chains health, drift, and test in order" {
  run_setup
  local f="$HOME/workspace/infrastructure/scripts/run.sh"
  # the three run_target calls appear inside the check_all block,
  # in this order
  sed -n '/check_all)/,/;;/p' "$f" | grep -q 'run_target health'
  sed -n '/check_all)/,/;;/p' "$f" | grep -q 'run_target drift'
  sed -n '/check_all)/,/;;/p' "$f" | grep -q 'run_target test'
}

@test "tasks.json has bootstrap/test/check_all tasks routing through run.sh" {
  run_setup
  local f="$HOME/workspace/.vscode/tasks.json"
  grep -q 'run.sh bootstrap' "$f"
  grep -q 'run.sh test' "$f"
  grep -q 'run.sh check_all' "$f"
}

@test "migrate restarts docker after runtime config, not just enable --now" {
  run_setup
  local f="$HOME/workspace/infrastructure/scripts/migrate_docker_backend.sh"
  # apt starts dockerd during install, so `enable --now` alone never
  # re-reads the nvidia-ctk daemon.json — an explicit restart must
  # be present (GPU regression guard)
  grep -q 'systemctl restart docker' "$f"
  ! grep -q 'systemctl enable --now docker' "$f"
}

@test "revert masks the native service and migrate unmasks it (WSL restart resurrection guard)" {
  run_setup
  local f="$HOME/$MIGRATE_SCRIPT_REL"
  # Desktop's Apply & Restart bounces the distro; a disabled-but-not-
  # masked unit came back enabled+active through that cycle on real
  # hardware — mask/unmask is the durable pair
  grep -q 'systemctl mask docker' "$f"
  grep -q 'systemctl unmask docker' "$f"
}

@test "windows interop leakage is named and does not block --migrate" {
  run_setup
  local f="$HOME/$MIGRATE_SCRIPT_REL" bin="$TEST_HOME/fakebin"
  # a virgin distro with Windows PATH interop exposes Desktop's
  # Windows CLI under /mnt/<drive>/ (finding) — must be
  # labeled as leakage, not "native", and migrate must proceed
  local w="$TEST_HOME/mnt/c/Program Files/Docker/Docker/resources/bin"
  mkdir -p "$w" "$bin"
  printf '#!/bin/sh\ntrue\n' > "$w/docker"; chmod +x "$w/docker"
  ln -sf "$w/docker" "$bin/docker"
  PATH="$bin:$PATH" run bash "$f" --check
  [ "$status" -eq 0 ]
  [[ "$output" == *"interop"* ]]
  [[ "$output" != *"(native docker-ce)"* ]]
  PATH="$bin:$PATH" run bash "$f" --migrate
  [[ "$output" != *"REFUSING"* ]]
}

# ── Hermes project mount (--project=<name>) ──────────────────────
# Deliberately NOT a new compose YAML fragment: hermes/hermes_claude/
# hermes_codex/hermes_all are four DIFFERENTLY-NAMED services, so a
# single fragment file can't merge a volume into whichever one is
# actually running. `docker compose run`'s own -v/-w flags sidestep
# that — they apply to whatever service name is invoked, no matter
# which. These are static/grep checks matching this suite's existing
# style for run.sh targets; the dynamic behavior (the actual -v/-w
# splice into a real compose invocation) was verified by hand against
# a stub docker capturing its exact argv, all four ephemeral targets
# plus the -r combination, before this suite was written.

@test "run.sh parses --project=<name> and validates the project directory exists" {
  run_setup
  local f="$HOME/workspace/infrastructure/scripts/run.sh"
  grep -q -- '--project=\*' "$f"
  grep -q 'HERMES_PROJECT' "$f"
  grep -q 'No such project dir' "$f"
}

@test "run.sh's project mount is read-write at a fixed /workspace path, not project-named" {
  run_setup
  local f="$HOME/workspace/infrastructure/scripts/run.sh"
  grep -q 'project_mount_args' "$f"
  grep -q -- '-v \${PROJECTS_DIR}/\${HERMES_PROJECT}:/workspace -w /workspace' "$f"
}

@test "--project splices into all four ephemeral hermes targets, not the dashboards" {
  run_setup
  local f="$HOME/workspace/infrastructure/scripts/run.sh"
  grep -q 'run --rm \$(project_mount_args) hermes$' "$f"
  grep -q 'run --rm \$(project_mount_args) hermes_claude' "$f"
  grep -q 'run --rm \$(project_mount_args) hermes_codex' "$f"
  grep -q 'run --rm \$(project_mount_args) hermes_all' "$f"
  # dashboards use `up -d`, which never gets project_mount_args spliced in
  ! grep -q 'up -d.*project_mount_args' "$f"
}

@test "--project on an unsupported target (dashboard/dev/etc.) refuses instead of silently no-op'ing" {
  run_setup
  local f="$HOME/workspace/infrastructure/scripts/run.sh"
  grep -q 'has no effect on' "$f"
  grep -q 'hermes|hermes_claude|hermes_codex|hermes_all) : ;;' "$f"
}

@test "--project is documented in run.sh --help output" {
  run_setup
  local f="$HOME/workspace/infrastructure/scripts/run.sh"
  grep -q -- '--project=<name>' "$f"
  grep -q 'workdir=/workspace' "$f"
}

# ── Hermes project mount on the DASHBOARD variants ───────────────
# The ephemeral targets use docker compose run's own -v/-w flags
# (no new compose file needed — see the tests above). Dashboards use
# `up -d`, which doesn't take run-time mount overrides, so THIS half
# genuinely needs compose fragments — one per dashboard, deliberately
# not shared, since a shared file listing all four service names
# would make compose treat the other three as new, incomplete
# standalone services (no image/build) that `up -d` would also try
# to start. Structural safety (exactly one service per fragment,
# matching its own filename) was verified with a real YAML parser
# before these files were embedded; the dynamic compose-invocation
# behavior (each dashboard splicing its OWN matching fragment, never
# another one) was verified by hand against a stub docker capturing
# argv for all four dashboard variants, before this suite was written.

@test "the four dashboard project-mount fragments are embedded" {
  run_setup
  for f in hermes_dashboard_project.yaml hermes_dashboard_with_claude_project.yaml \
           hermes_dashboard_with_codex_project.yaml hermes_dashboard_with_all_project.yaml; do
    [ -f "$HOME/workspace/infrastructure/compose/$f" ]
  done
}

@test "each dashboard project-mount fragment defines EXACTLY one service, matching its own filename" {
  run_setup
  for f in hermes_dashboard_project.yaml hermes_dashboard_with_claude_project.yaml \
           hermes_dashboard_with_codex_project.yaml hermes_dashboard_with_all_project.yaml; do
    local path="$HOME/workspace/infrastructure/compose/$f"
    # exactly one top-level entry under services: (2-space indent, not 4+)
    local n; n=$(grep -cE '^  [a-z_]+:$' "$path")
    [ "$n" -eq 1 ]
    # and it's the service name embedded in the fragment's own filename
    local svc; svc="${f%_project.yaml}"
    grep -q "^  ${svc}:\$" "$path"
  done
}

@test "each dashboard fragment mounts \${HERMES_PROJECT} read-write at /workspace" {
  run_setup
  for f in hermes_dashboard_project.yaml hermes_dashboard_with_claude_project.yaml \
           hermes_dashboard_with_codex_project.yaml hermes_dashboard_with_all_project.yaml; do
    local path="$HOME/workspace/infrastructure/compose/$f"
    grep -q '\${PROJECTS_DIR}/\${HERMES_PROJECT}:/workspace' "$path"
    grep -q 'working_dir: /workspace' "$path"
  done
}

@test "run.sh exports HERMES_PROJECT (compose YAML interpolation needs a real env var, not just a shell var)" {
  run_setup
  local f="$HOME/workspace/infrastructure/scripts/run.sh"
  grep -q 'export HERMES_PROJECT=' "$f"
}

@test "run.sh splices each dashboard's OWN matching fragment via dashboard_project_flag" {
  run_setup
  local f="$HOME/workspace/infrastructure/scripts/run.sh"
  grep -q 'dashboard_project_flag' "$f"
  grep -q '\$(dashboard_project_flag hermes_dashboard)' "$f"
  grep -q '\$(dashboard_project_flag hermes_dashboard_with_claude)' "$f"
  grep -q '\$(dashboard_project_flag hermes_dashboard_with_codex)' "$f"
  grep -q '\$(dashboard_project_flag hermes_dashboard_with_all)' "$f"
}

@test "--project's unsupported-target guard now allows all four dashboard targets too" {
  run_setup
  local f="$HOME/workspace/infrastructure/scripts/run.sh"
  grep -q 'dashboard|dashboard_claude|dashboard_codex|dashboard_all) : ;;' "$f"
}

@test "health_check.sh verifies all four dashboard project-mount fragments" {
  run_setup
  run bash "$HOME/workspace/infrastructure/scripts/health_check.sh"
  [ "$status" -eq 0 ]
  for f in hermes_dashboard_project.yaml hermes_dashboard_with_claude_project.yaml \
           hermes_dashboard_with_codex_project.yaml hermes_dashboard_with_all_project.yaml; do
    [[ "$output" == *"compose/$f"* ]]
  done
}

# ── Default working directory for Hermes writes ────
# Ergonomics fix, NOT a permission expansion — HERMES_WRITE_SAFE_ROOT
# stays exactly /opt/data:/vault/agent_inbox in every profile,
# unchanged. This only changes where a container STARTS (so a
# relative-path write lands in agent_inbox by default), not what it
# CAN write to. Confirmed real fix for the underlying write problem
# was workdir= + a relative filename together (see
# delegation_phrasing.md) — this makes that the default instead of
# something that must be typed every time. Note: Hermes's terminal
# tool doesn't reliably pick up a container's own default working_dir
# for delegated commands (a separate, already-documented finding) —
# so the explicit workdir= clause in delegation phrasing stays the
# reliable path; this is a backstop, not a guarantee.

@test "all eight Hermes profiles default their working directory to agent_inbox" {
  run_setup
  for f in hermes.yaml hermes_claude.yaml hermes_codex.yaml hermes_all.yaml \
           hermes_dashboard.yaml hermes_dashboard_with_claude.yaml \
           hermes_dashboard_with_codex.yaml hermes_dashboard_with_all.yaml; do
    grep -q 'working_dir: /vault/agent_inbox' "$HOME/workspace/infrastructure/compose/$f"
  done
}

@test "the working_dir default does NOT expand HERMES_WRITE_SAFE_ROOT — still exactly the vault inbox" {
  run_setup
  for f in hermes.yaml hermes_claude.yaml hermes_codex.yaml hermes_all.yaml \
           hermes_dashboard.yaml hermes_dashboard_with_claude.yaml \
           hermes_dashboard_with_codex.yaml hermes_dashboard_with_all.yaml; do
    local path="$HOME/workspace/infrastructure/compose/$f"
    grep -q 'HERMES_WRITE_SAFE_ROOT=/opt/data:/vault/agent_inbox' "$path"
    # exactly one write-safe-root line — never a wider one snuck in
    local n; n=$(grep -c 'HERMES_WRITE_SAFE_ROOT=' "$path")
    [ "$n" -eq 1 ]
  done
}

# ── agent_inbox gets its own nested git repo (finding) ──
# codex exec's trust check wants .git DIRECTLY in the invoked
# directory — the vault's own top-level repo, one directory up,
# does not satisfy it. Confirmed in real testing: a bare `git init`
# with ZERO commits was sufficient; --skip-git-repo-check alone,
# with no .git present anywhere, was never enough across many
# real attempts. Deliberately excluded from the vault's own git
# tracking (see the .gitignore test below) so it doesn't show up
# there as a confusing nested "gitlink" entry.

@test "agent_inbox has its own nested git repo, separate from the vault's" {
  run_setup
  run git -C "$HOME/workspace/vault/agent_inbox" rev-parse --is-inside-work-tree
  [ "$status" -eq 0 ]
  [ "$output" = "true" ]
}

@test "agent_inbox's nested repo is genuinely its own — not just inheriting the vault's" {
  run_setup
  local inbox_root vault_root
  inbox_root="$(git -C "$HOME/workspace/vault/agent_inbox" rev-parse --show-toplevel)"
  vault_root="$(git -C "$HOME/workspace/vault" rev-parse --show-toplevel)"
  [ "$inbox_root" != "$vault_root" ]
  [ -d "$HOME/workspace/vault/agent_inbox/.git" ]
}

@test "the vault's own .gitignore excludes agent_inbox/ from its tracking" {
  run_setup
  grep -q '^agent_inbox/$' "$HOME/workspace/vault/.gitignore"
}

@test "running setup twice does not re-init or break agent_inbox's nested repo" {
  run_setup
  # HEAD intentionally unset (no commits — a bare init is sufficient
  # per the real-world fix); assert on is-inside-work-tree stability
  # instead, which is what actually matters and what codex checks.
  local before; before="$(git -C "$HOME/workspace/vault/agent_inbox" rev-parse --is-inside-work-tree 2>&1 || true)"
  run bash "$SETUP_SCRIPT"
  [ "$status" -eq 0 ]
  local after; after="$(git -C "$HOME/workspace/vault/agent_inbox" rev-parse --is-inside-work-tree 2>&1 || true)"
  [ "$before" = "$after" ]
  [ "$after" = "true" ]
}

@test "health_check.sh verifies agent_inbox's nested git repo" {
  run_setup
  run bash "$HOME/workspace/infrastructure/scripts/health_check.sh"
  [ "$status" -eq 0 ]
  [[ "$output" == *"agent_inbox has its own nested git repo"* ]]
}

# ── Interactive menu supports --project= too ────────
# The flag-based path (run.sh --project=<name> hermes_all) already
# existed; this closes the gap for the bare-menu path — option 20
# prompts for a project name, then which of the 8 supported targets.

@test "the interactive menu has an option for a project-mounted target" {
  run_setup
  local f="$HOME/workspace/infrastructure/scripts/run.sh"
  grep -q 'hermes/dashboard with a project mounted' "$f"
  grep -q '20)' "$f"
}

@test "menu option 20 validates the project directory before proceeding" {
  run_setup
  local f="$HOME/workspace/infrastructure/scripts/run.sh"
  # same validation shape as the flag path: refuse + list available projects
  sed -n '/^    20)/,/;;/p' "$f" | grep -q 'No such project dir'
  sed -n '/^    20)/,/;;/p' "$f" | grep -q 'Available projects'
}

@test "menu option 20 exports HERMES_PROJECT before calling run_target" {
  run_setup
  local f="$HOME/workspace/infrastructure/scripts/run.sh"
  sed -n '/^    20)/,/;;/p' "$f" | grep -q 'export HERMES_PROJECT="\$p"'
}

@test "menu option 20 allows blank input for no project mount (not forced)" {
  run_setup
  local f="$HOME/workspace/infrastructure/scripts/run.sh"
  sed -n '/^    20)/,/;;/p' "$f" | grep -q 'if \[ -n "\$p" \]'
}

# --- Codex bubblewrap sandbox prerequisite (root-caused) --

@test "all six codex-capable compose files allow user namespaces (codex bwrap sandbox)" {
  run_setup
  # workspace-write = bubblewrap = unprivileged user namespaces, which
  # docker-ce's default seccomp profile blocks — regression guard for
  # the laptop finding: writes failed while codex exited 0.
  for f in dev sandbox hermes_codex hermes_all \
           hermes_dashboard_with_codex hermes_dashboard_with_all; do
    grep -q "seccomp=unconfined" \
      "$HOME/workspace/infrastructure/compose/$f.yaml"
  done
}

@test "offline profiles (docs, review) deliberately keep the default seccomp profile" {
  run_setup
  # codex can't function offline anyway (network_mode: none), and
  # review is the deliberately most-restricted profile — the override
  # must not leak into them.
  ! grep -q "seccomp=unconfined" \
    "$HOME/workspace/infrastructure/compose/docs.yaml"
  ! grep -q "seccomp=unconfined" \
    "$HOME/workspace/infrastructure/compose/review.yaml"
}

@test "the seccomp override carries its root-cause comment, not just the bare line" {
  run_setup
  # House rule: a non-obvious security-relevant line must explain
  # itself in place. The full note lives in hermes_codex.yaml; every
  # other carrier at least points at bubblewrap/user namespaces.
  grep -q "bubblewrap" \
    "$HOME/workspace/infrastructure/compose/hermes_codex.yaml"
  grep -q "USER NAMESPACE" \
    "$HOME/workspace/infrastructure/compose/hermes_codex.yaml"
}

@test "health_check.sh verifies the seccomp override on all six codex-capable files" {
  run_setup
  run bash "$HOME/workspace/infrastructure/scripts/health_check.sh"
  [ "$status" -eq 0 ]
  [[ "$output" == *"allows user namespaces"* ]]
  [[ "$output" == *"keeps default seccomp"* ]]
}

# --- Codex sandbox runtime: bubblewrap + version pin ---

@test "all three codex-capable Dockerfiles install system bubblewrap" {
  run_setup
  # codex 0.147.0's "bundled bubblewrap" fallback panics when absent
  # (launcher.rs, RUST_LOG trace) — system bwrap is the fix for the
  # shell-tool leg of the sandbox.
  for d in agent hermes_codex hermes_all; do
    grep -q "bubblewrap" \
      "$HOME/workspace/infrastructure/docker/$d/Dockerfile"
  done
}

@test "codex is version-pinned in every Dockerfile — no floating releases/latest" {
  run_setup
  for d in hermes_codex hermes_all; do
    grep -q "CODEX_VERSION=rust-v" \
      "$HOME/workspace/infrastructure/docker/$d/Dockerfile"
    ! grep -q "releases/latest" \
      "$HOME/workspace/infrastructure/docker/$d/Dockerfile"
  done
  grep -q "@openai/codex@" \
    "$HOME/workspace/infrastructure/docker/agent/Dockerfile"
}

# --- agent_inbox output subfolders ---

@test "agent_inbox ships with reports/ research/ sessions/ subfolders, gitkept" {
  run_setup
  # Organization inside the single writable funnel — every tool can
  # write here because the whole inbox MOUNT is rw; no second
  # writable root, no HERMES_WRITE_SAFE_ROOT change.
  for sub in reports research sessions; do
    [ -d "$HOME/workspace/vault/agent_inbox/$sub" ]
    [ -f "$HOME/workspace/vault/agent_inbox/$sub/.gitkeep" ]
  done
}

@test "inbox subfolders survive a second setup run (idempotent, nested repo intact)" {
  run_setup
  run_setup
  [ "$status" -eq 0 ]
  [ -d "$HOME/workspace/vault/agent_inbox/reports" ]
  [ -d "$HOME/workspace/vault/agent_inbox/.git" ]
}

# --- docker_clean: containers/images per-ITEM, not per-category ---

@test "docker_clean shows numbered per-item selection for containers and images" {
  run_setup
  local f="$HOME/workspace/infrastructure/scripts/run.sh"
  local block; block=$(sed -n '/^    docker_clean)/,/^    ;;$/p' "$f")
  echo "$block" | grep -q '== Stopped containers =='
  echo "$block" | grep -q '== Unused images =='
  echo "$block" | grep -q '== Build cache =='
  echo "$block" | grep -q '== Unused networks =='
  # regression guard: no blanket "Proceed?" and no category-wide
  # "Remove unused images? [y/N]" left — both replaced by per-item
  ! echo "$block" | grep -q 'Proceed? \[y/N\]'
  ! echo "$block" | grep -q 'Remove images not used by any container? \[y/N\]'
  echo "$block" | grep -q "Remove which? (numbers, 'all', or blank to skip):"
}

@test "docker_clean's images list excludes anything backing a container (running or stopped)" {
  run_setup
  local f="$HOME/workspace/infrastructure/scripts/run.sh"
  local block; block=$(sed -n '/^    docker_clean)/,/^    ;;$/p' "$f")
  # regression guard for the near-miss this whole feature exists to
  # prevent: ollama/ollama (a real multi-GB re-pull, not a cheap
  # rebuild) must never be offered for removal while still in use —
  # the used-image-ID filter is what keeps it off the list
  echo "$block" | grep -q "docker ps -aq | xargs -r docker inspect --format '{{.Image}}'"
  echo "$block" | grep -q "dc_used_ids"
  echo "$block" | grep -q "dc_unused"
}

@test "docker_clean accepts 'all', comma-separated, and space-separated selections" {
  run_setup
  local f="$HOME/workspace/infrastructure/scripts/run.sh"
  local block; block=$(sed -n '/^    docker_clean)/,/^    ;;$/p' "$f")
  echo "$block" | grep -q 'dc_i_sel = "all"\|dc_i_sel="all"\|"\$dc_i_sel" = "all"'
  echo "$block" | grep -q 'dc_i_sel//,/ '
  echo "$block" | grep -q 'dc_c_sel//,/ '
}

@test "docker_clean rejects an out-of-range selection instead of silently misbehaving" {
  run_setup
  local f="$HOME/workspace/infrastructure/scripts/run.sh"
  local block; block=$(sed -n '/^    docker_clean)/,/^    ;;$/p' "$f")
  echo "$block" | grep -q 'skipped invalid selection'
}

@test "docker_clean skips a category the user declines, prunes only what's confirmed" {
  run_setup
  local f="$HOME/workspace/infrastructure/scripts/run.sh"
  local block; block=$(sed -n '/^    docker_clean)/,/^    ;;$/p' "$f")
  echo "$block" | grep -q 'skipped: containers'
  echo "$block" | grep -q 'skipped: images'
  echo "$block" | grep -q 'skipped: build cache'
  echo "$block" | grep -q 'skipped: networks'
}

@test "docker_clean's read prompts are well-formed (no empty-varname reads)" {
  run_setup
  local f="$HOME/workspace/infrastructure/scripts/run.sh"
  local block; block=$(sed -n '/^    docker_clean)/,/^    ;;$/p' "$f")
  # every `read -r -p "..."` line in this block must end in a real
  # variable name, not an empty string — the bug an earlier revision
  # fixed and this guards against reintroducing
  echo "$block" | grep 'read -r -p' | grep -qvE '""\s*$'
}

@test "docker_clean shows what each category would remove BEFORE asking" {
  run_setup
  local f="$HOME/workspace/infrastructure/scripts/run.sh"
  local block; block=$(sed -n '/^    docker_clean)/,/^    ;;$/p' "$f")
  echo "$block" | grep -q "docker ps -a --filter status=exited"
  echo "$block" | grep -q "docker images --format"
  echo "$block" | grep -q "docker system df | grep -E \"TYPE|Build Cache\""
  echo "$block" | grep -q "docker network ls --filter dangling=true"
  # containers listing appears before its own prompt, not after
  local before_read
  before_read=$(echo "$block" | grep -n "docker ps -a --filter status=exited\|Remove which?" | head -2)
  echo "$before_read" | head -1 | grep -q "docker ps -a"
}

@test "docker_clean skips even asking when a category is already empty" {
  run_setup
  local f="$HOME/workspace/infrastructure/scripts/run.sh"
  local block; block=$(sed -n '/^    docker_clean)/,/^    ;;$/p' "$f")
  echo "$block" | grep -q "(none — nothing to remove)"
}

@test "docker_clean's networks category auto-clears stale compose-* containers first (footgun fix)" {
  run_setup
  local f="$HOME/workspace/infrastructure/scripts/run.sh"
  local block; block=$(sed -n '/^    docker_clean)/,/^    ;;$/p' "$f")
  # regression guard for: network prune deleting a network that a
  # stopped compose-* container still referenced, breaking the next
  # `up` with "failed to set up container networking: network ...
  # not found" — hit for real once already
  echo "$block" | grep -q "docker ps -aq --filter name=compose- --filter status=exited"
  echo "$block" | grep -q "docker rm -f \$stale_compose"
  # and this happens INSIDE the networks section, before the prune —
  # not as a separate manual step the user has to remember
  local networks_section
  networks_section=$(echo "$block" | sed -n '/== Unused networks ==/,$p')
  echo "$networks_section" | grep -q "stale_compose"
}

# --- ddgs baked into every hermes Dockerfile (web_search backend) ---

@test "all three hermes Dockerfiles install ddgs via uv and import-check it" {
  run_setup
  for d in hermes_claude hermes_codex hermes_all; do
    f="$HOME/workspace/infrastructure/docker/$d/Dockerfile"
    grep -q "uv pip install --python /opt/hermes/.venv/bin/python3 ddgs" "$f"
    grep -q "import ddgs" "$f"
  done
}

@test "ddgs install does NOT use plain pip — this image's venv has no pip module" {
  run_setup
  # regression guard: confirmed by hand that
  # `pip`/`pip3`/`python3 -m pip` are all absent from this venv;
  # only `uv pip install --python ...` works. Never revert to pip
  # without re-verifying the base image has grown one.
  for d in hermes_claude hermes_codex hermes_all; do
    f="$HOME/workspace/infrastructure/docker/$d/Dockerfile"
    ! grep -qE '(^|[^-])\bpip install ddgs' "$f"
  done
}

@test "all three hermes Dockerfiles install uv itself before using it for ddgs" {
  run_setup
  # regression guard: nousresearch/hermes-agent:latest silently
  # stopped shipping `uv` on PATH (2026-10), so `uv pip install ...
  # ddgs` failed with "uv: not found" / exit 127 even though the
  # ddgs line itself was correct. Fix is installing uv via astral.sh
  # immediately before the ddgs step — assert both that it's present
  # AND that it comes first, not just that it exists somewhere.
  for d in hermes_claude hermes_codex hermes_all; do
    f="$HOME/workspace/infrastructure/docker/$d/Dockerfile"
    grep -q "curl -LsSf https://astral.sh/uv/install.sh | sh" "$f"
    grep -q "mv /root/.local/bin/uv /usr/local/bin/uv" "$f"

    install_line="$(grep -n "astral.sh/uv/install.sh" "$f" | head -1 | cut -d: -f1)"
    ddgs_line="$(grep -n "uv pip install --python .*ddgs" "$f" | head -1 | cut -d: -f1)"
    [ -n "$install_line" ]
    [ -n "$ddgs_line" ]
    [ "$install_line" -lt "$ddgs_line" ]
  done
}

# --- git identity seeded for hermes-home (agent_inbox commits) ---

@test "seed_secrets writes a git identity for the hermes user's HOME" {
  run_setup
  local f="$HOME/.secrets/hermes-home/home/.gitconfig"
  [ -f "$f" ]
  grep -q "email" "$f"
  grep -q "name" "$f"
  # regression guard: agent_inbox's nested repo needs SOME identity
  # to commit at all — "Author identity unknown" is the failure this
  # exists to prevent, hit for real via Hermes's own Review/Commit UI
  grep -q "@" "$f"
}

@test "the git identity seed never overwrites a value the user already set" {
  run_setup
  local f="$HOME/.secrets/hermes-home/home/.gitconfig"
  echo -e "[user]\n\temail = custom@example.com\n\tname = Custom Name" > "$f"
  run_setup
  grep -q "custom@example.com" "$f"
  ! grep -q "hermes@localhost" "$f"
}

# ── Relocatable workspace root ───────────────────────────────────
# init.sh lets the user pick ANY folder for the workspace and hands it
# to setup.sh as INIT_WORKSPACE_ROOT. These pin the properties that make
# that safe: everything lands in the chosen root, nothing leaks into
# ~/workspace, workspace.env stays valid for BOTH its readers (the shell
# and `docker compose --env-file`), and the default root still produces
# exactly the file every existing install already has (no --verify
# drift for anyone who never picks a custom folder).

# `! grep ...` in the middle of a test never fails it (bash exempts
# negated commands from errexit/the ERR trap) — this does.
refute_grep() { if grep "$@"; then return 1; fi; }

@test "default root: workspace.env is byte-identical to the historical file" {
  run_setup
  diff - "$HOME/workspace/infrastructure/workspace.env" << 'EOF'
WORKSPACE_ROOT="$HOME/workspace"
PROJECTS_DIR="$WORKSPACE_ROOT/projects"
VAULT_DIR="$WORKSPACE_ROOT/vault"
AI_DIR="$WORKSPACE_ROOT/ai"
INFRA_DIR="$WORKSPACE_ROOT/infrastructure"
MODELS_DIR="$WORKSPACE_ROOT/models"
BACKUPS_DIR="$WORKSPACE_ROOT/backups"
ARCHIVES_DIR="$WORKSPACE_ROOT/archives"
SECRETS_DIR="$HOME/.secrets"
EOF
}

@test "INIT_WORKSPACE_ROOT relocates the whole workspace and leaves ~/workspace alone" {
  export INIT_WORKSPACE_ROOT="$HOME/ai-lab"
  run_setup
  for d in projects vault ai infrastructure models backups archives; do
    [ -e "$HOME/ai-lab/$d" ]
  done
  [ -x "$HOME/ai-lab/infrastructure/scripts/run.sh" ]
  [ -f "$HOME/ai-lab/.vscode/tasks.json" ]
  # the regression this guards: any leftover hard-coded $HOME/workspace
  # would quietly create a second tree here
  [ ! -e "$HOME/workspace" ]
}

@test "a root under HOME is written to workspace.env as \$HOME/<rest> (portable, not a baked-in path)" {
  export INIT_WORKSPACE_ROOT="$HOME/ai-lab"
  run_setup
  grep -qxF 'WORKSPACE_ROOT="$HOME/ai-lab"' "$HOME/ai-lab/infrastructure/workspace.env"
}

@test "a root outside HOME is written to workspace.env as an absolute path" {
  local outside; outside="$(mktemp -d)"
  export INIT_WORKSPACE_ROOT="$outside/ws"
  run_setup
  grep -qxF "WORKSPACE_ROOT=\"$outside/ws\"" "$outside/ws/infrastructure/workspace.env"
  rm -rf "$outside"
}

@test "a relocated workspace.env resolves, when sourced, to that root's folders" {
  export INIT_WORKSPACE_ROOT="$HOME/ai-lab"
  run_setup
  run bash -c 'source "$1"; echo "$VAULT_DIR|$PROJECTS_DIR|$INFRA_DIR|$SECRETS_DIR"' _ "$HOME/ai-lab/infrastructure/workspace.env"
  [ "$output" = "$HOME/ai-lab/vault|$HOME/ai-lab/projects|$HOME/ai-lab/infrastructure|$HOME/.secrets" ]
}

@test "workspace.env stays compose-compatible: plain KEY=\"value\" lines, no command substitution" {
  # it is passed to `docker compose --env-file` as well as sourced —
  # compose understands literals and \$VAR references, never \$(...)
  local f
  for r in "$HOME/workspace" "$HOME/ai-lab"; do
    export INIT_WORKSPACE_ROOT="$r"
    run_setup
    f="$r/infrastructure/workspace.env"
    refute_grep -q '\$(' "$f"
    refute_grep -qvE '^[A-Z_]+="[^`]*"$' "$f"
  done
}

@test "--verify reports zero drift on a relocated root" {
  export INIT_WORKSPACE_ROOT="$HOME/ai-lab"
  run_setup
  run bash "$SETUP_SCRIPT" --verify
  [ "$status" -eq 0 ]
  [[ "$output" == *"0 drifted or missing"* ]]
}

@test "run.sh finds its compose files in a relocated root (derived from its own location)" {
  export INIT_WORKSPACE_ROOT="$HOME/ai-lab"
  run_setup
  run bash "$HOME/ai-lab/infrastructure/scripts/run.sh" --help
  [ "$status" -eq 0 ]
  [[ "$output" != *"compose/ not found"* ]]
}

@test "health_check reads the relocated workspace.env and finds the relocated tree" {
  export INIT_WORKSPACE_ROOT="$HOME/ai-lab"
  run_setup
  run bash "$HOME/ai-lab/infrastructure/scripts/health_check.sh"
  [[ "$output" == *"OK    workspace.env"* ]]
  [[ "$output" == *"OK    ai/workspace_map.md"* ]]
  [[ "$output" != *"FAIL  workspace.env"* ]]
}

@test "setup.sh refuses roots that must never become a workspace" {
  local bad
  for bad in "/" "$HOME" "/mnt/c/ws" "$HOME/has space"; do
    INIT_WORKSPACE_ROOT="$bad" run bash "$SETUP_SCRIPT"
    [ "$status" -eq 2 ]
  done
  [ ! -e "$HOME/workspace" ]
  [ ! -e "$HOME/has space" ]
}

@test "setup.sh derives the root from its own location at <root>/infrastructure/bootstrap/" {
  # this is where run.sh drift / --verify run it from on a renamed root
  mkdir -p "$HOME/lab/infrastructure/bootstrap"
  cp "$SETUP_SCRIPT" "$HOME/lab/infrastructure/bootstrap/setup.sh"
  run bash "$HOME/lab/infrastructure/bootstrap/setup.sh"
  [ -x "$HOME/lab/infrastructure/scripts/run.sh" ]
  [ ! -e "$HOME/workspace" ]
}

@test "setup.sh derives the root from <root>/init/ too (where init.sh stages it)" {
  mkdir -p "$HOME/lab/init" "$HOME/lab/infrastructure"
  cp "$SETUP_SCRIPT" "$HOME/lab/init/setup.sh"
  run bash "$HOME/lab/init/setup.sh"
  [ -x "$HOME/lab/infrastructure/scripts/run.sh" ]
  [ ! -e "$HOME/workspace" ]
}

@test "an explicit INIT_WORKSPACE_ROOT beats a location-derived root" {
  mkdir -p "$HOME/lab/infrastructure/bootstrap"
  cp "$SETUP_SCRIPT" "$HOME/lab/infrastructure/bootstrap/setup.sh"
  INIT_WORKSPACE_ROOT="$HOME/elsewhere" run bash "$HOME/lab/infrastructure/bootstrap/setup.sh"
  [ -x "$HOME/elsewhere/infrastructure/scripts/run.sh" ]
  [ ! -e "$HOME/lab/infrastructure/scripts" ]
}

# ── run.sh update: refresh the tools, never the data ─────────────

# A workspace plus a fake `docker`/`curl` on PATH. The docker stub logs
# every call, reports which images "exist" via STUB_IMAGES (space
# separated tags), and swaps the hermes base image id when `pull`
# runs if STUB_HERMES_NEW is set. Nothing here touches real Docker.
update_ws() {
  run_setup
  UPD_RUN="$HOME/workspace/infrastructure/scripts/run.sh"
  mkdir -p "$HOME/bin"
  export STUB_LOG="$HOME/docker.log" STUB_DIR="$HOME"
  : > "$STUB_LOG"
  echo h1 > "$HOME/hermes_id"
  cat > "$HOME/bin/docker" <<'STUB'
#!/usr/bin/env bash
echo "docker $*" >> "$STUB_LOG"
last="${@: -1}"
case "$1 $2" in
  "image inspect")
    case "$last" in
      ollama/ollama) echo sha256:aaa; exit 0 ;;
      nousresearch/hermes-agent) cat "$STUB_DIR/hermes_id"; exit 0 ;;
    esac
    for t in $STUB_IMAGES; do [ "$t" = "$last" ] && { echo sha256:img; exit 0; }; done
    exit 1 ;;
  "pull nousresearch/hermes-agent")
    [ -n "${STUB_HERMES_NEW:-}" ] && echo "$STUB_HERMES_NEW" > "$STUB_DIR/hermes_id" ;;
  "ps --format") echo compose-ollama-1 ;;
  "run --rm") echo "2.1.0 (Claude Code)" ;;
  "exec compose-ollama-1") [ "$4" = "--version" ] && echo "ollama version is 0.99.0" ; [ "$4" = "list" ] && printf 'NAME\nm1\nm2\n' ;;
esac
exit 0
STUB
  cat > "$HOME/bin/curl" <<'STUB'
#!/usr/bin/env bash
echo '{"tag_name": "rust-v0.150.0"}'
STUB
  chmod +x "$HOME/bin/docker" "$HOME/bin/curl"
  export PATH="$HOME/bin:$PATH"
}

@test "run.sh has an update target that is documented in --help and the menu" {
  run_setup
  local f="$HOME/workspace/infrastructure/scripts/run.sh"
  grep -q "update)" "$f"
  run bash "$f" --help
  [[ "$output" == *"update <what>"* ]]
  [[ "$output" == *"run.sh --project=hydrogen-sky dashboard_all"* ]]   # --help is not truncated
  grep -q '"update  *— update' "$f"
  grep -q '1-21 please' "$f"
  bash -n "$f"
}

@test "tasks.json carries an Update task with a pickString input" {
  run_setup
  local t="$HOME/workspace/.vscode/tasks.json"
  grep -q 'run.sh update ${input:updateTarget}' "$t"
  grep -q '"id": "updateTarget"' "$t"
}

@test "update with no or an unknown component prints usage and fails" {
  update_ws
  run bash "$UPD_RUN" update
  [ "$status" -eq 1 ]
  [[ "$output" == *"Usage: run.sh update"* ]]
  run bash "$UPD_RUN" update nonsense
  [ "$status" -eq 1 ]
}

@test "update ollama pulls the image, recreates through compose, and says models are kept" {
  update_ws
  run bash "$UPD_RUN" update ollama
  [ "$status" -eq 0 ]
  grep -q 'ollama.yaml pull ollama' "$STUB_LOG"
  grep -q 'ollama.yaml up -d ollama' "$STUB_LOG"
  [[ "$output" == *"ollama version is 0.99.0"* ]]
  [[ "$output" == *"models kept: 2 pulled"* ]]
  [[ "$output" == *"already current"* ]]
}

@test "update hermes: unchanged base image means no rebuild" {
  update_ws
  export STUB_IMAGES="compose-hermes_claude"
  run bash "$UPD_RUN" update hermes
  [ "$status" -eq 0 ]
  grep -q 'docker pull nousresearch/hermes-agent' "$STUB_LOG"
  [[ "$output" == *"nothing to rebuild"* ]]
  refute_grep -q '^docker build' "$STUB_LOG"
}

@test "update hermes: a new base image rebuilds only the images that already exist" {
  update_ws
  export STUB_IMAGES="compose-hermes_claude compose-hermes_dashboard_with_claude" STUB_HERMES_NEW=h2
  run bash "$UPD_RUN" update hermes
  [ "$status" -eq 0 ]
  grep -q '^docker build -t compose-hermes_claude -t compose-hermes_dashboard_with_claude .*docker/hermes_claude$' "$STUB_LOG"
  refute_grep -q 'docker/hermes_codex' "$STUB_LOG"
  refute_grep -q 'docker/hermes_all' "$STUB_LOG"
  [[ "$output" == *"skipped"* ]]
  [[ "$output" == *"smoke_test.sh"* ]]
}

@test "update claude rebuilds with --no-cache and never pulls the Hermes base image" {
  update_ws
  export STUB_IMAGES="compose-sandbox compose-hermes_claude"
  run bash "$UPD_RUN" update claude
  [ "$status" -eq 0 ]
  grep -q '^docker build --no-cache -t compose-sandbox .*docker/agent$' "$STUB_LOG"
  grep -q '^docker build --no-cache -t compose-hermes_claude .*docker/hermes_claude$' "$STUB_LOG"
  refute_grep -q -- '--pull' "$STUB_LOG"
  refute_grep -q '^docker pull' "$STUB_LOG"
  refute_grep -q 'docker/hermes_codex' "$STUB_LOG"
  [[ "$output" == *"claude in compose-sandbox: 2.1.0"* ]]
}

@test "update codex is check-only: reports pinned vs latest and changes no file" {
  update_ws
  local before after
  before="$(find "$HOME/workspace/infrastructure/docker" -type f -exec cksum {} + | sort)"
  run bash "$UPD_RUN" update codex
  after="$(find "$HOME/workspace/infrastructure/docker" -type f -exec cksum {} + | sort)"
  [ "$status" -eq 0 ]
  [ "$before" = "$after" ]
  [[ "$output" == *"pinned in the images: 0.147.0"* ]]
  [[ "$output" == *"latest release:       0.150.0"* ]]
  [[ "$output" == *"smoke_test.sh"* ]]
  refute_grep -q '^docker build' "$STUB_LOG"
}

@test "update all is ollama + claude + codex check, and leaves hermes out on purpose" {
  update_ws
  export STUB_IMAGES="compose-sandbox"
  run bash "$UPD_RUN" update all
  [ "$status" -eq 0 ]
  [[ "$output" == *"== Ollama =="* ]]
  [[ "$output" == *"== Claude Code"* ]]
  [[ "$output" == *"== Codex"* ]]
  [[ "$output" == *"hermes is not part of 'all'"* ]]
  refute_grep -q 'docker pull nousresearch' "$STUB_LOG"
}

@test "update never deletes anything: no rm, prune, or volume removal in its code" {
  run_setup
  local f="$HOME/workspace/infrastructure/scripts/run.sh" block
  block="$(sed -n '/^_img_id() {/,/^run_target() {/p' "$f")"
  [[ -n "$block" ]]
  [[ "$block" != *"docker rm"* && "$block" != *"docker rmi"* && "$block" != *"image rm"* \
     && "$block" != *"prune"* && "$block" != *"docker volume"* ]]
  refute_grep -qE "(^|[ ;&])rm +-" <<<"$block"   # a bare rm -rf (docker run --rm is fine)
}

# ── Ollama network binding (loopback by default) ─────────────────
# Ollama has no login of its own, so the published port decides who
# can use the models. Default: this machine only. Opening it to the
# LAN is a deliberate OLLAMA_BIND setting, announced on every launch.
# Containers in the stack reach Ollama by service name on the compose
# network and are unaffected either way. Behaviour tests reuse the
# stubbed docker from update_ws; nothing here touches real Docker.

@test "ollama.yaml publishes on loopback by default, overridable only through OLLAMA_BIND" {
  run_setup
  local f="$HOME/workspace/infrastructure/compose/ollama.yaml"
  grep -qF -- '- "${OLLAMA_BIND:-127.0.0.1}:11434:11434"' "$f"
  # the old all-interfaces form must not come back
  refute_grep -qE '^[[:space:]]*-[[:space:]]*"?11434:11434' "$f"
}

@test "no compose file publishes a port on every interface" {
  run_setup
  local f line n=0
  for f in "$HOME/workspace/infrastructure/compose/"*.yaml; do
    while IFS= read -r line; do
      n=$((n+1))
      case "$line" in
        '"127.0.0.1:'*|'"${OLLAMA_BIND:-127.0.0.1}:'*) ;;
        *) echo "published beyond loopback in $(basename "$f"): $line"; return 1 ;;
      esac
    done < <(awk '/^[[:space:]]*ports:/ {p=1; next}
                  p && /^[[:space:]]*#/ {next}
                  p && /^[[:space:]]*-/ {sub(/^[[:space:]]*-[[:space:]]*/, ""); print; next}
                  {p=0}' "$f")
  done
  [ "$n" -ge 5 ]   # ollama + the four dashboards: the scan really saw them
}

@test "run.sh starts Ollama silently when the binding is the loopback default" {
  update_ws
  run bash "$UPD_RUN" models
  [ "$status" -eq 0 ]
  grep -q 'ollama.yaml up -d ollama' "$STUB_LOG"
  [[ "$output" != *"WARNING"* ]]
}

@test "OLLAMA_BIND=0.0.0.0 in workspace.env still starts Ollama, with a loud warning" {
  update_ws
  echo 'OLLAMA_BIND="0.0.0.0"' >> "$HOME/workspace/infrastructure/workspace.env"
  run bash "$UPD_RUN" models
  [ "$status" -eq 0 ]
  [[ "$output" == *"WARNING: Ollama is published on 0.0.0.0:11434"* ]]
  [[ "$output" == *"ollama_down"* ]]          # says how to go back
  grep -q 'ollama.yaml up -d ollama' "$STUB_LOG"
}

@test "the binding warning fires for other targets that start Ollama too, once per invocation" {
  update_ws
  run env OLLAMA_BIND=0.0.0.0 bash "$UPD_RUN" update ollama
  [ "$status" -eq 0 ]
  [[ "$output" == *"WARNING: Ollama is published on 0.0.0.0:11434"* ]]
  # once per invocation, however many compose calls the target makes
  [ "$(grep -c 'WARNING: Ollama is published' <<<"$output")" -eq 1 ]
}

@test "the shell environment wins over workspace.env for OLLAMA_BIND, as it does in compose" {
  update_ws
  echo 'OLLAMA_BIND="0.0.0.0"' >> "$HOME/workspace/infrastructure/workspace.env"
  run env OLLAMA_BIND=127.0.0.1 bash "$UPD_RUN" models
  [ "$status" -eq 0 ]
  [[ "$output" != *"WARNING"* ]]
}

@test "an OLLAMA_BIND that is not an IPv4 address is refused before anything starts" {
  update_ws
  local bad
  for bad in localhost '*' '0.0.0.0:11434' 'all' '::'; do
    : > "$STUB_LOG"
    run env OLLAMA_BIND="$bad" bash "$UPD_RUN" models
    [ "$status" -eq 1 ]
    [[ "$output" == *"is not an IPv4 address"* ]]
    [[ "$output" == *"Nothing was started"* ]]
    refute_grep -q ' up ' "$STUB_LOG"
  done
}

@test "the binding check lives in compose(), the one place every launch goes through" {
  run_setup
  local f="$HOME/workspace/infrastructure/scripts/run.sh" block
  block="$(sed -n '/^compose() {/,/^}/p' "$f")"
  [[ "$block" == *"ollama_bind_check"* ]]
  # and nothing starts ollama behind its back with a bare docker compose call
  [ "$(grep -c 'docker compose ' <<<"$(grep -v '^[[:space:]]*#' "$f" | grep -v 'echo')")" -eq 1 ]
}

@test "health_check reports the configured Ollama binding, and warns when it is opened" {
  run_setup
  local h="$HOME/workspace/infrastructure/scripts/health_check.sh"
  run bash "$h"
  [[ "$output" == *"OK    compose/ollama.yaml publishes on loopback unless OLLAMA_BIND is set"* ]]
  [[ "$output" == *"INFO  configured binding: 127.0.0.1 (this machine only)"* ]]
  echo 'OLLAMA_BIND="0.0.0.0"' >> "$HOME/workspace/infrastructure/workspace.env"
  run bash "$h"
  [[ "$output" == *"WARN  configured binding: 0.0.0.0 (OLLAMA_BIND)"* ]]
}

@test "health_check fails an install whose ollama.yaml still has the all-interfaces port" {
  run_setup
  local f="$HOME/workspace/infrastructure/compose/ollama.yaml"
  sed -i 's|- "${OLLAMA_BIND:-127.0.0.1}:11434:11434"|- "11434:11434"|' "$f"
  grep -qF -- '- "11434:11434"' "$f"
  run bash "$HOME/workspace/infrastructure/scripts/health_check.sh"
  [[ "$output" == *"FAIL  compose/ollama.yaml publishes on loopback unless OLLAMA_BIND is set"* ]]
}

@test "health_check compares a running Ollama container's real binding with the configured one" {
  update_ws
  local h="$HOME/workspace/infrastructure/scripts/health_check.sh"
  # a container created before the change: still on every interface
  cat > "$HOME/bin/docker" <<'STUB'
#!/usr/bin/env bash
case "$1" in
  ps)   echo compose-ollama-1 ;;
  port) printf '%s\n' "${STUB_PORT:-0.0.0.0}:11434" '[::]:11434' ;;
esac
exit 0
STUB
  chmod +x "$HOME/bin/docker"
  run bash "$h"
  [[ "$output" == *"FAIL  running Ollama container publishes on the configured address (live: 0.0.0.0;"* ]]
  [[ "$output" == *"ollama_down"* ]]
  # recreated: now matches
  export STUB_PORT=127.0.0.1
  run bash "$h"
  [[ "$output" == *"OK    running Ollama container publishes on the configured address (live: 127.0.0.1;"* ]]
}

# ── --upgrade: existing installs receive changed generated files ──
# create_file_if_missing never updates a file that exists, so before
# this mode a fix only reached an install after deleting the live file
# by hand. --upgrade replaces what was never edited (keeping a .bak),
# and leaves anything edited alone (writing a .new beside it). The
# rule that matters most: a hand-edited file is never overwritten.

UPG_INFRA() { echo "$HOME/workspace/infrastructure"; }
tree_hash() {  # every file under the workspace and ~/.secrets, git internals excluded
  ( cd "$HOME" && find workspace .secrets -type f -not -path '*/.git/*' -print0 2>/dev/null \
      | sort -z | xargs -0 sha256sum | sha256sum )
}
# Put a generated file back to "what an older release wrote, never
# edited": different content, with the manifest saying so.
make_stale() {
  local f="$1" rel="${1#"$HOME/workspace/"}" m; m="$(UPG_INFRA)/.generated-manifest"
  echo "# line from an older release" >> "$f"
  grep -vF "  $rel" "$m" > "$m.tmp" || true
  echo "$(sha256sum "$f" | cut -d' ' -f1)  $rel" >> "$m.tmp"
  mv "$m.tmp" "$m"
}

@test "bootstrap records every generated file in the manifest, and no scaffold" {
  run_setup
  local m; m="$(UPG_INFRA)/.generated-manifest"
  [ -s "$m" ]
  [ "$(wc -l < "$m")" -eq 29 ]
  ( cd "$HOME/workspace" && sha256sum --quiet -c "$m" )     # every hash matches its file
  refute_grep -qE '  (ai|infrastructure/ai)/(me|workspace_map)\.md$|  vault/(skill_map|current_context)\.md$' "$m"
}

@test "--upgrade refuses when there is no install, and creates nothing" {
  run bash "$SETUP_SCRIPT" --upgrade
  [ "$status" -eq 1 ]
  [[ "$output" == *"no install found"* ]]
  [ ! -e "$HOME/workspace" ]
  [ ! -e "$HOME/.secrets" ]
}

@test "--dry-run without --upgrade, two modes at once, and unknown flags are usage errors" {
  local args
  for args in "--dry-run" "--verify --dry-run" "--verify --upgrade" "--upgrade --nope" "--nope"; do
    # shellcheck disable=SC2086
    run bash "$SETUP_SCRIPT" $args
    [ "$status" -eq 2 ]
    [[ "$output" == *"usage:"* ]]
  done
  [ ! -e "$HOME/workspace" ]
}

@test "--upgrade on an up-to-date install changes nothing" {
  run_setup
  local before; before="$(tree_hash)"
  run bash "$SETUP_SCRIPT" --upgrade
  [ "$status" -eq 0 ]
  [[ "$output" == *"0 replaced, 0 created, 0 edited by you (left alone), 29 already current"* ]]
  [ "$(tree_hash)" = "$before" ]
  [ -z "$(find "$HOME/workspace" -name '*.bak' -o -name '*.new')" ]
}

@test "--upgrade replaces an untouched older file and keeps the old one as .bak" {
  run_setup
  local f; f="$(UPG_INFRA)/compose/ollama.yaml"
  make_stale "$f"
  local old; old="$(sha256sum "$f" | cut -d' ' -f1)"
  run bash "$SETUP_SCRIPT" --upgrade
  [ "$status" -eq 0 ]
  [[ "$output" == *"replaced:"*"ollama.yaml (old one kept as ollama.yaml.bak)"* ]]
  [[ "$output" == *"1 replaced, 0 created, 0 edited by you"* ]]
  [ "$(sha256sum "$f.bak" | cut -d' ' -f1)" = "$old" ]
  refute_grep -q "older release" "$f"
  run bash "$SETUP_SCRIPT" --verify          # live tree is embedded content again
  [ "$status" -eq 0 ]
  ( cd "$HOME/workspace" && sha256sum --quiet -c "$(UPG_INFRA)/.generated-manifest" )
}

@test "--upgrade never overwrites a hand-edited file: it writes .new beside it" {
  run_setup
  local f; f="$(UPG_INFRA)/compose/dev.yaml"
  echo "# hand-edited by a human" >> "$f"
  local mine; mine="$(sha256sum "$f" | cut -d' ' -f1)"
  run bash "$SETUP_SCRIPT" --upgrade
  [ "$status" -eq 0 ]
  [[ "$output" == *"EDITED:"*"dev.yaml (left alone; new version written to dev.yaml.new)"* ]]
  [[ "$output" == *"0 replaced, 0 created, 1 edited by you"* ]]
  [ "$(sha256sum "$f" | cut -d' ' -f1)" = "$mine" ]         # byte for byte untouched
  [ ! -e "$f.bak" ]
  refute_grep -q "hand-edited" "$f.new"                     # .new is the embedded version
  # running it again is stable: still untouched, still reported
  run bash "$SETUP_SCRIPT" --upgrade
  [[ "$output" == *"1 edited by you"* ]]
  [ "$(sha256sum "$f" | cut -d' ' -f1)" = "$mine" ]
}

@test "taking the .new by hand settles an edited file on the next --upgrade" {
  run_setup
  local f; f="$(UPG_INFRA)/compose/dev.yaml"
  echo "# hand-edited by a human" >> "$f"
  bash "$SETUP_SCRIPT" --upgrade >/dev/null
  mv "$f.new" "$f"
  run bash "$SETUP_SCRIPT" --upgrade
  [[ "$output" == *"0 edited by you (left alone), 29 already current"* ]]
}

@test "--upgrade creates a generated file that is missing" {
  run_setup
  rm "$(UPG_INFRA)/compose/docs.yaml" "$(UPG_INFRA)/scripts/health_check.sh"
  run bash "$SETUP_SCRIPT" --upgrade
  [ "$status" -eq 0 ]
  [[ "$output" == *"0 replaced, 2 created"* ]]
  [ -f "$(UPG_INFRA)/compose/docs.yaml" ]
  [ -x "$(UPG_INFRA)/scripts/health_check.sh" ]             # exec bit restored too
}

@test "--upgrade keeps a replaced script executable" {
  run_setup
  make_stale "$(UPG_INFRA)/scripts/run.sh"
  bash "$SETUP_SCRIPT" --upgrade >/dev/null
  [ -x "$(UPG_INFRA)/scripts/run.sh" ]
  bash -n "$(UPG_INFRA)/scripts/run.sh"
}

@test "--upgrade --dry-run prints the plan and changes nothing at all" {
  run_setup
  make_stale "$(UPG_INFRA)/compose/ollama.yaml"                 # would be replaced
  echo "# hand-edited" >> "$(UPG_INFRA)/compose/dev.yaml"       # would get a .new
  rm "$(UPG_INFRA)/compose/docs.yaml"                           # would be created
  local before; before="$(tree_hash)"
  local head_before; head_before="$(git -C "$(UPG_INFRA)" rev-parse HEAD)"
  run bash "$SETUP_SCRIPT" --upgrade --dry-run
  [ "$status" -eq 0 ]
  [[ "$output" == *"would replace:"*"ollama.yaml"* ]]
  [[ "$output" == *"would create:"*"docs.yaml"* ]]
  [[ "$output" == *"EDITED:"*"dev.yaml (would be left alone"* ]]
  [[ "$output" == *"dry run, nothing was changed): 1 to replace, 1 to create, 1 edited by you"* ]]
  [ "$(tree_hash)" = "$before" ]
  [ "$(git -C "$(UPG_INFRA)" rev-parse HEAD)" = "$head_before" ]
  # flag order does not matter
  run bash "$SETUP_SCRIPT" --dry-run --upgrade
  [ "$status" -eq 0 ]
  [ "$(tree_hash)" = "$before" ]
}

@test "--upgrade never replaces or shadows a scaffold the user filled in" {
  run_setup
  echo "my own notes" >> "$HOME/workspace/ai/me.md"
  echo "my context" >> "$HOME/workspace/vault/current_context.md"
  local before; before="$(tree_hash)"
  run bash "$SETUP_SCRIPT" --upgrade
  [ "$status" -eq 0 ]
  [[ "$output" == *"yours:"*"me.md (scaffold, never replaced)"* ]]
  [ "$(tree_hash)" = "$before" ]
  [ ! -e "$HOME/workspace/ai/me.md.new" ]
}

@test "an install from the release before the manifest gets the Ollama loopback fix" {
  run_setup
  local f; f="$(UPG_INFRA)/compose/ollama.yaml"
  rm "$(UPG_INFRA)/.generated-manifest"                         # that release wrote none
  # rebuild that release's ollama.yaml exactly: no comment block, port on every interface
  sed -i -e '/# Loopback by default: only this machine/,/# created, a restart does not change it\./d' \
         -e 's|- "${OLLAMA_BIND:-127.0.0.1}:11434:11434"|- "11434:11434"|' "$f"
  grep -qF -- '- "11434:11434"' "$f"
  run bash "$SETUP_SCRIPT" --upgrade
  [ "$status" -eq 0 ]
  [[ "$output" == *"replaced:"*"ollama.yaml"* ]]
  grep -qF -- '- "${OLLAMA_BIND:-127.0.0.1}:11434:11434"' "$f"
  grep -qF -- '- "11434:11434"' "$f.bak"
  [[ "$output" == *"Compose files changed"* ]]                  # and says containers need a restart
}

@test "with no manifest, a file that matches no release is treated as edited" {
  run_setup
  local f; f="$(UPG_INFRA)/compose/ollama.yaml"
  rm "$(UPG_INFRA)/.generated-manifest"
  echo "# nobody's release ever wrote this" >> "$f"
  local mine; mine="$(sha256sum "$f" | cut -d' ' -f1)"
  run bash "$SETUP_SCRIPT" --upgrade
  [[ "$output" == *"EDITED:"*"ollama.yaml"* ]]
  [ "$(sha256sum "$f" | cut -d' ' -f1)" = "$mine" ]
  [ -f "$f.new" ]
  # the untouched rest got recorded, so the manifest is back
  [ "$(wc -l < "$(UPG_INFRA)/.generated-manifest")" -eq 28 ]
}

@test "a plain re-run of setup.sh never records an edited file as untouched" {
  run_setup
  local f m; f="$(UPG_INFRA)/compose/dev.yaml"; m="$(UPG_INFRA)/.generated-manifest"
  echo "# hand-edited" >> "$f"
  run_setup
  refute_grep -qF "$(sha256sum "$f" | cut -d' ' -f1)" "$m"
  run bash "$SETUP_SCRIPT" --upgrade
  [[ "$output" == *"EDITED:"*"dev.yaml"* ]]
}

@test "--upgrade touches generated files only: no docker, no secrets, no vault content" {
  run_setup
  mkdir -p "$HOME/bin"
  printf '#!/usr/bin/env bash\necho "docker $*" >> "%s/docker.log"\nexit 0\n' "$HOME" > "$HOME/bin/docker"
  chmod +x "$HOME/bin/docker"
  echo "a note" > "$HOME/workspace/vault/research/note.md"
  local sec; sec="$(cd "$HOME" && find .secrets -type f -print0 | sort -z | xargs -0 sha256sum | sha256sum)"
  local vhead; vhead="$(git -C "$HOME/workspace/vault" rev-parse HEAD)"
  make_stale "$(UPG_INFRA)/compose/ollama.yaml"
  PATH="$HOME/bin:$PATH" run bash "$SETUP_SCRIPT" --upgrade
  [ "$status" -eq 0 ]
  [ ! -e "$HOME/docker.log" ]
  [ "$(cd "$HOME" && find .secrets -type f -print0 | sort -z | xargs -0 sha256sum | sha256sum)" = "$sec" ]
  [ "$(git -C "$HOME/workspace/vault" rev-parse HEAD)" = "$vhead" ]     # the user's note was not committed for them
  [ "$(cat "$HOME/workspace/vault/research/note.md")" = "a note" ]
}

@test "--upgrade commits once in the infrastructure repo and keeps .bak/.new out of git" {
  run_setup
  make_stale "$(UPG_INFRA)/compose/ollama.yaml"
  echo "# hand-edited" >> "$(UPG_INFRA)/compose/dev.yaml"
  git -C "$(UPG_INFRA)" add -A . && git -C "$(UPG_INFRA)" commit -q -m "state before upgrade"
  local n; n="$(git -C "$(UPG_INFRA)" rev-list --count HEAD)"
  run bash "$SETUP_SCRIPT" --upgrade
  [[ "$output" == *"Committed in the infrastructure repo"* ]]
  [ "$(git -C "$(UPG_INFRA)" rev-list --count HEAD)" -eq $((n+1)) ]
  [ "$(git -C "$(UPG_INFRA)" log -1 --format=%s)" = "Infrastructure repo: upgrade" ]
  [ -f "$(UPG_INFRA)/compose/ollama.yaml.bak" ] && [ -f "$(UPG_INFRA)/compose/dev.yaml.new" ]
  [ -z "$(git -C "$(UPG_INFRA)" ls-files '*.bak' '*.new')" ]
  [ -z "$(git -C "$(UPG_INFRA)" status --porcelain)" ]
}

@test "--upgrade works on a relocated workspace root" {
  INIT_WORKSPACE_ROOT="$HOME/ai-lab" run bash "$SETUP_SCRIPT"
  local f="$HOME/ai-lab/infrastructure/compose/dev.yaml"
  echo "# hand-edited" >> "$f"
  INIT_WORKSPACE_ROOT="$HOME/ai-lab" run bash "$SETUP_SCRIPT" --upgrade
  [ "$status" -eq 0 ]
  [[ "$output" == *"1 edited by you (left alone), 28 already current"* ]]
  [ ! -e "$HOME/workspace" ]
  # manifest paths are relative to the root, so the folder can be renamed
  refute_grep -q "$HOME" "$HOME/ai-lab/infrastructure/.generated-manifest"
}

@test "the known-pristine table is well-formed and lists nothing that is current" {
  run_setup
  local tbl; tbl="$(sed -n "/<< 'KNOWN_PRISTINE_EOF'\$/,/^KNOWN_PRISTINE_EOF\$/p" "$SETUP_SCRIPT" | sed '1d;$d')"
  [ -n "$tbl" ]
  refute_grep -qvE '^[0-9a-f]{64}  [A-Za-z0-9._/-]+$' <<<"$tbl"
  # a current hash in the table would be dead weight and hide a stale table
  refute_grep -qxFf "$(UPG_INFRA)/.generated-manifest" <<<"$tbl"
}

@test "run.sh upgrade hands over to bootstrap/setup.sh --upgrade, with --dry-run passed through" {
  run_setup
  local r; r="$(UPG_INFRA)/scripts/run.sh"
  run bash "$r" upgrade
  [ "$status" -eq 1 ]
  [[ "$output" == *"copy the new setup.sh there first"* ]]      # nothing staged yet
  mkdir -p "$(UPG_INFRA)/bootstrap"
  cp "$SETUP_SCRIPT" "$(UPG_INFRA)/bootstrap/setup.sh"
  echo "# hand-edited" >> "$(UPG_INFRA)/compose/dev.yaml"
  local before; before="$(tree_hash)"
  run bash "$r" upgrade --dry-run
  [ "$status" -eq 0 ]
  [[ "$output" == *"dry run, nothing was changed"* ]]
  [ "$(tree_hash)" = "$before" ]
  run bash "$r" upgrade
  [ "$status" -eq 0 ]
  [[ "$output" == *"1 edited by you (left alone)"* ]]
  run bash "$r" upgrade --force
  [ "$status" -eq 1 ]
  [[ "$output" == *"Usage: run.sh upgrade [--dry-run]"* ]]
}

@test "run.sh upgrade survives replacing run.sh itself (exec, not a child process)" {
  run_setup
  local r; r="$(UPG_INFRA)/scripts/run.sh"
  mkdir -p "$(UPG_INFRA)/bootstrap"
  cp "$SETUP_SCRIPT" "$(UPG_INFRA)/bootstrap/setup.sh"
  grep -q 'exec bash "$INFRA/bootstrap/setup.sh" --upgrade' "$r"
  make_stale "$r"
  run bash "$r" upgrade
  [ "$status" -eq 0 ]
  [[ "$output" == *"replaced:"*"run.sh (old one kept as run.sh.bak)"* ]]
  bash -n "$r"
  refute_grep -q "older release" "$r"
}

@test "upgrade is in run.sh --help, the menu, and tasks.json" {
  run_setup
  local r; r="$(UPG_INFRA)/scripts/run.sh"
  run bash "$r" --help
  [[ "$output" == *"upgrade [--dry-run]"* ]]
  [[ "$output" == *"run.sh --project=hydrogen-sky dashboard_all"* ]]   # --help still not truncated
  grep -q 'bootstrap/upgrade/test/check_all' "$r"
  grep -q 'run.sh upgrade --dry-run' "$HOME/workspace/.vscode/tasks.json"
  python3 -c 'import sys,re,json; json.loads(re.sub(r"^\s*//.*$", "", open(sys.argv[1]).read(), flags=re.M))' "$HOME/workspace/.vscode/tasks.json"
}

# ── update: free-space warning before image rebuilds ─────────────
# A rebuild that runs out of disk fails with errors that never mention
# disk space. Warn first, never block, never clean anything.

disk_ws() {  # update_ws plus a docker root that exists and a df we control
  update_ws
  mkdir -p "$HOME/dockerroot"
  cat > "$HOME/bin/docker" <<'STUB'
#!/usr/bin/env bash
echo "docker $*" >> "$STUB_LOG"
case "$1" in
  info)  echo "$STUB_DIR/dockerroot" ;;
  image) [ "${@: -1}" = "compose-sandbox" ] && echo sha256:img || exit 1 ;;
  run)   echo "2.1.0 (Claude Code)" ;;
esac
exit 0
STUB
  cat > "$HOME/bin/df" <<'STUB'
#!/usr/bin/env bash
printf 'Filesystem 1024-blocks Used Available Capacity Mounted on\n/dev/x 100 1 %s 1%% /\n' "$((STUB_FREE_GB * 1048576))"
STUB
  chmod +x "$HOME/bin/docker" "$HOME/bin/df"
}

@test "update claude warns when Docker's disk is low, points at docker_clean, and still rebuilds" {
  disk_ws
  STUB_FREE_GB=4 run bash "$UPD_RUN" update claude
  [ "$status" -eq 0 ]
  [[ "$output" == *"WARNING: only 4 GB free where Docker keeps its data"* ]]
  [[ "$output" == *"run.sh docker_clean"* ]]
  grep -q '^docker build --no-cache' "$STUB_LOG"                # warned, not blocked
  refute_grep -qE 'prune|docker rmi|image rm' "$STUB_LOG"       # and cleaned nothing itself
}

@test "update claude says how much is free and does not warn when there is room" {
  disk_ws
  STUB_FREE_GB=80 run bash "$UPD_RUN" update claude
  [ "$status" -eq 0 ]
  [[ "$output" == *"disk: 80 GB free for Docker"* ]]
  [[ "$output" != *"WARNING: only"* ]]
}

@test "the free-space threshold is UPDATE_MIN_FREE_GB (default 10)" {
  disk_ws
  STUB_FREE_GB=10 run bash "$UPD_RUN" update claude
  [[ "$output" != *"WARNING: only"* ]]
  STUB_FREE_GB=9 run bash "$UPD_RUN" update claude
  [[ "$output" == *"WARNING: only 9 GB free"* ]]
  STUB_FREE_GB=30 UPDATE_MIN_FREE_GB=50 run bash "$UPD_RUN" update claude
  [[ "$output" == *"WARNING: only 30 GB free"* ]]
}

@test "when Docker's data folder cannot be seen the check says so instead of guessing" {
  update_ws                                                     # its docker stub prints nothing for `info`
  export STUB_IMAGES="compose-sandbox"
  run bash "$UPD_RUN" update claude
  [ "$status" -eq 0 ]
  [[ "$output" == *"free disk space not checked"* ]]
  [[ "$output" != *"WARNING: only"* ]]
}

@test "update ollama and update codex do not run the disk check (no rebuild involved)" {
  disk_ws
  STUB_FREE_GB=1 run bash "$UPD_RUN" update codex
  [[ "$output" != *"free where Docker"* ]]
}

# ── run.sh login / run.sh auth: sign-in without the long docker lines ──
# The logins live under ~/.secrets and every container mounts them, so
# one sign-in in the sandbox image covers all. `auth` tests for real
# (a one-word request), because a saved login can be refused by the
# server while looking fine locally.

auth_ws() {  # update_ws, with a docker stub whose claude/codex results we control
  update_ws
  cat > "$HOME/bin/docker" <<'STUB'
#!/usr/bin/env bash
echo "docker $*" >> "$STUB_LOG"
case " $* " in
  " ps "*)                    printf '%s' "${STUB_PS:-}" ;;
  *" exec "*"command -v claude"*) exit "${STUB_HAS_CLAUDE_RC:-0}" ;;
  *" exec "*" claude -p "*)   exit "${STUB_EXEC_CLAUDE_RC:-0}" ;;
  *" claude -p "*)            [ -n "${STUB_CLAUDE_OUT:-}" ] && printf '%s\n' "$STUB_CLAUDE_OUT"; exit "${STUB_CLAUDE_RC:-0}" ;;
  *" codex login status"*)    [ -n "${STUB_CODEX_OUT:-}" ] && printf '%s\n' "$STUB_CODEX_OUT"; exit "${STUB_CODEX_RC:-0}" ;;
esac
exit 0
STUB
  chmod +x "$HOME/bin/docker"
}

@test "run.sh login needs claude or codex, and calls nothing otherwise" {
  auth_ws
  local a
  for a in "" "hermes" "--force"; do
    : > "$STUB_LOG"
    # shellcheck disable=SC2086
    LOGIN_ASSUME_TTY=1 run bash "$UPD_RUN" login $a
    [ "$status" -eq 1 ]
    [[ "$output" == *"Usage: run.sh login <claude|codex>"* ]]
    [ ! -s "$STUB_LOG" ]
  done
}

@test "run.sh login refuses without a terminal instead of failing inside docker" {
  auth_ws
  run bash "$UPD_RUN" login claude < /dev/null
  [ "$status" -eq 1 ]
  [[ "$output" == *"needs a terminal"* ]]
  [ ! -s "$STUB_LOG" ]
}

@test "run.sh login claude signs in through the sandbox image, then checks it for real" {
  auth_ws
  LOGIN_ASSUME_TTY=1 run bash "$UPD_RUN" login claude
  [ "$status" -eq 0 ]
  grep -q -- '-f sandbox.yaml run --rm sandbox claude auth login$' "$STUB_LOG"
  grep -q -- 'sandbox timeout 90 claude -p' "$STUB_LOG"
  [[ "$output" == *"OK    Claude Code: signed in"* ]]
}

@test "run.sh login codex uses the device-code flow, never the plain login" {
  auth_ws
  LOGIN_ASSUME_TTY=1 run bash "$UPD_RUN" login codex
  [ "$status" -eq 0 ]
  grep -q -- '-f sandbox.yaml run --rm sandbox codex login --device-auth$' "$STUB_LOG"
  [[ "$output" == *"OK    Codex: a login is saved"* ]]
  refute_grep -q 'claude' "$STUB_LOG"
}

@test "run.sh auth reports both tools signed in and exits 0" {
  auth_ws
  run bash "$UPD_RUN" auth
  [ "$status" -eq 0 ]
  [[ "$output" == *"OK    Claude Code: signed in (answered a test request)"* ]]
  [[ "$output" == *"OK    Codex: a login is saved (not tested with a real request)"* ]]
}

@test "run.sh auth shows Claude Code's own error and the one command that fixes it" {
  auth_ws
  STUB_CLAUDE_RC=1 STUB_CLAUDE_OUT="Failed to authenticate: this login reached its time limit and cannot be renewed." \
    run bash "$UPD_RUN" auth
  [ "$status" -eq 1 ]
  [[ "$output" == *"FAIL  Claude Code: Failed to authenticate: this login reached its time limit"* ]]
  [[ "$output" == *"fix: run.sh login claude"* ]]
  [[ "$output" == *"OK    Codex"* ]]                 # one failing does not hide the other
}

@test "run.sh auth tells a hung request apart from a sign-in problem" {
  auth_ws
  STUB_CLAUDE_RC=124 run bash "$UPD_RUN" auth
  [ "$status" -eq 1 ]
  [[ "$output" == *"no answer in 90 seconds"* ]]
  [[ "$output" != *"fix: run.sh login claude"* ]]
}

@test "run.sh auth reports a missing Codex login with its fix" {
  auth_ws
  STUB_CODEX_RC=1 STUB_CODEX_OUT="Not logged in" run bash "$UPD_RUN" auth
  [ "$status" -eq 1 ]
  [[ "$output" == *"FAIL  Codex: Not logged in"* ]]
  [[ "$output" == *"fix: run.sh login codex"* ]]
}

@test "run.sh auth also tests Claude inside a running Hermes container, as the hermes user" {
  auth_ws
  export STUB_PS=$'compose-hermes_dashboard_with_all-1\ncompose-ollama-1\n'
  run bash "$UPD_RUN" auth
  [ "$status" -eq 0 ]
  grep -q -- 'exec -u 1000 -e HOME=/opt/data/home compose-hermes_dashboard_with_all-1 timeout 90 claude -p' "$STUB_LOG"
  [[ "$output" == *"OK    compose-hermes_dashboard_with_all-1: Claude Code works in this running container"* ]]
  refute_grep -q 'exec.*compose-ollama-1' "$STUB_LOG"          # only Hermes containers
}

@test "a running container that still refuses the login gets the restart instruction" {
  auth_ws
  export STUB_PS=$'compose-hermes_dashboard_with_all-1\n'
  STUB_EXEC_CLAUDE_RC=1 run bash "$UPD_RUN" auth
  [ "$status" -eq 1 ]
  [[ "$output" == *"OK    Claude Code: signed in"* ]]                    # the saved login itself is fine
  [[ "$output" == *"FAIL  compose-hermes_dashboard_with_all-1"* ]]
  [[ "$output" == *"fix: run.sh down, then start it again"* ]]
}

@test "a running Hermes container without Claude Code is skipped, not failed" {
  auth_ws
  export STUB_PS=$'compose-hermes_dashboard-1\n'
  STUB_HAS_CLAUDE_RC=1 run bash "$UPD_RUN" auth
  [ "$status" -eq 0 ]
  [[ "$output" != *"compose-hermes_dashboard-1"* ]]
}

@test "login and auth are in run.sh --help and tasks.json" {
  run_setup
  run bash "$HOME/workspace/infrastructure/scripts/run.sh" --help
  [[ "$output" == *"login <claude|codex>"* ]]
  [[ "$output" == *"run.sh --project=hydrogen-sky dashboard_all"* ]]   # --help still not truncated
  grep -q 'run.sh login claude' "$HOME/workspace/.vscode/tasks.json"
  grep -q 'run.sh auth"' "$HOME/workspace/.vscode/tasks.json"
}

# ── One Hermes at a time: chat profiles vs a running dashboard ────
# Hermes v0.23 routes every chat through a gateway recorded in the
# shared hermes-home. With a dashboard running, a chat profile exits
# with "Gateway connection failed; no local fallback". run.sh says
# why before launching, instead of letting that error appear.

@test "a chat profile is refused while a dashboard is running, with the reason and the fix" {
  auth_ws
  export STUB_PS=$'compose-ollama-1\ncompose-hermes_dashboard_with_all-1\n'
  local t
  for t in hermes hermes_claude hermes_codex hermes_all; do
    : > "$STUB_LOG"
    run bash "$UPD_RUN" "$t"
    [ "$status" -eq 1 ]
    [[ "$output" == *"A Hermes dashboard is already running: compose-hermes_dashboard_with_all-1"* ]]
    [[ "$output" == *"Gateway connection failed; no local fallback"* ]]
    [[ "$output" == *"run.sh down"* ]]
    refute_grep -q ' run --rm' "$STUB_LOG"                     # nothing was launched
    refute_grep -q ' up -d' "$STUB_LOG"                        # not even Ollama
  done
}

@test "chat profiles start normally when no dashboard is running" {
  auth_ws
  export STUB_PS=$'compose-ollama-1\n'
  run bash "$UPD_RUN" hermes_codex
  [ "$status" -eq 0 ]
  grep -q -- '-f hermes_codex.yaml run --rm' "$STUB_LOG"
  [[ "$output" != *"dashboard is already running"* ]]
}

@test "another chat container or a stopped dashboard does not trigger the refusal" {
  auth_ws
  export STUB_PS=$'compose-hermes_codex-run-210e620fd3bf\ncompose-ollama-1\n'   # docker ps lists running only
  run bash "$UPD_RUN" hermes_all
  [ "$status" -eq 0 ]
  grep -q -- '-f hermes_all.yaml run --rm' "$STUB_LOG"
}

@test "HERMES_ALLOW_PARALLEL=1 skips the one-Hermes check" {
  auth_ws
  export STUB_PS=$'compose-hermes_dashboard-1\n'
  HERMES_ALLOW_PARALLEL=1 run bash "$UPD_RUN" hermes
  [ "$status" -eq 0 ]
  grep -q -- '-f hermes.yaml run --rm' "$STUB_LOG"
}


# ── Codex companion program + plain-language delegation rules ────
# Codex's workspace tool is a separate program (codex-code-mode-host)
# that must sit next to the codex binary; the images used to carry
# only codex, and `codex exec` then answered "the workspace tool is
# unavailable". And Hermes follows a .hermes.md in its working folder,
# which is what makes "use codex to ..." work without the template.

@test "both Codex-capable Hermes images install codex-code-mode-host from the same pinned tag" {
  run_setup
  local d f
  for d in hermes_codex hermes_all; do
    f="$HOME/workspace/infrastructure/docker/$d/Dockerfile"
    grep -qF 'releases/download/${CODEX_VERSION}/codex-code-mode-host-x86_64-unknown-linux-musl.tar.gz' "$f"
    grep -qF 'mv /tmp/codex-code-mode-host-x86_64-unknown-linux-musl /usr/local/bin/codex-code-mode-host' "$f"
    grep -qF 'test -x /usr/local/bin/codex-code-mode-host' "$f"       # the build fails if it is not there
    # one pin for both programs: a second, different version must never appear
    [ "$(grep -c '^ARG CODEX_VERSION=' "$f")" -eq 1 ]
    refute_grep -qE 'codex-code-mode-host.*releases/latest|releases/latest.*codex-code-mode-host' "$f"
    # installed after codex itself, beside it
    [ "$(grep -n 'mv /tmp/codex-x86_64-unknown-linux-musl /usr/local/bin/codex' "$f" | cut -d: -f1)" -lt \
      "$(grep -n 'codex-code-mode-host-x86_64-unknown-linux-musl.tar.gz' "$f" | head -n 1 | cut -d: -f1)" ]
  done
}

@test "the Claude-only Hermes image does not pull the Codex companion" {
  run_setup
  refute_grep -q 'codex-code-mode-host' "$HOME/workspace/infrastructure/docker/hermes_claude/Dockerfile"
}

@test "health_check covers the Codex companion in both Dockerfiles and the rules file" {
  run_setup
  local h="$HOME/workspace/infrastructure/scripts/health_check.sh"
  run bash "$h"
  [[ "$output" == *"OK    docker/hermes_codex/Dockerfile installs codex-code-mode-host"* ]]
  [[ "$output" == *"OK    docker/hermes_all/Dockerfile installs codex-code-mode-host"* ]]
  [[ "$output" == *"OK    agent_inbox/.hermes.md present"* ]]
  sed -i '/codex-code-mode-host/d' "$HOME/workspace/infrastructure/docker/hermes_all/Dockerfile"
  rm "$HOME/workspace/vault/agent_inbox/.hermes.md"
  run bash "$h"
  [[ "$output" == *"FAIL  docker/hermes_all/Dockerfile installs codex-code-mode-host"* ]]
  [[ "$output" == *"FAIL  agent_inbox/.hermes.md present"* ]]
}

@test "setup creates agent_inbox/.hermes.md with both delegation commands and the no-substitution rule" {
  run_setup
  local f="$HOME/workspace/vault/agent_inbox/.hermes.md"
  [ -f "$f" ]
  grep -qF 'claude -p --permission-mode acceptEdits "<the task>"' "$f"
  grep -qF 'codex exec --skip-git-repo-check --sandbox workspace-write "<the task>"' "$f"
  grep -q 'pty=true' "$f" && grep -q 'pty not set' "$f"
  grep -q 'Do not' "$f" && grep -q 'write_file unless the user asks' "$f"
  grep -q 'Never an absolute path' "$f"
}

@test ".hermes.md is the user's: a re-run and an upgrade both leave an edited one alone" {
  run_setup
  local f="$HOME/workspace/vault/agent_inbox/.hermes.md"
  echo "- my own extra rule" >> "$f"
  local mine; mine="$(sha256sum "$f" | cut -d' ' -f1)"
  run_setup
  run bash "$SETUP_SCRIPT" --upgrade
  [ "$status" -eq 0 ]
  [[ "$output" == *"yours:"*".hermes.md (scaffold, never replaced)"* ]]
  [ "$(sha256sum "$f" | cut -d' ' -f1)" = "$mine" ]
  [ ! -e "$f.new" ] && [ ! -e "$f.bak" ]
  refute_grep -q 'hermes.md' "$HOME/workspace/infrastructure/.generated-manifest"
}

@test "an install from before the companion fix gets the new Dockerfiles and is told to rebuild" {
  run_setup
  local f="$HOME/workspace/infrastructure/docker/hermes_all/Dockerfile"
  rm "$HOME/workspace/infrastructure/.generated-manifest"
  # rebuild the previous release's Dockerfile exactly: no companion block
  sed -i '/^# codex-code-mode-host: the companion program/,/&& test -x \/usr\/local\/bin\/codex-code-mode-host$/d' "$f"
  refute_grep -q 'codex-code-mode-host' "$f"
  run bash "$SETUP_SCRIPT" --upgrade
  [ "$status" -eq 0 ]
  [[ "$output" == *"replaced:"*"hermes_all/Dockerfile"* ]]
  [[ "$output" == *"Dockerfiles changed"* ]]
  grep -q 'codex-code-mode-host' "$f"
}

# ── run.sh status [--json] (notes/interfaces.md) ─────────────────
# One summary of the stack for a person or, with --json, for a UI.
# Read-only. The JSON shape is an interface: fields are added, never
# renamed.

status_ws() {  # a workspace plus a docker stub describing a running stack
  update_ws
  cat > "$HOME/bin/docker" <<'STUB'
#!/usr/bin/env bash
echo "docker $*" >> "$STUB_LOG"
case "$1" in
  info) exit "${STUB_INFO_RC:-0}" ;;
  ps)   printf '%s' "${STUB_PS-compose-ollama-1|ollama/ollama:latest|Up 2 hours
compose-hermes_dashboard_with_all-1|compose-hermes_dashboard_with_all|Up 5 minutes
compose-hermes_codex-run-210e620fd3bf|compose-hermes_codex|Up 1 second
some-other-container|postgres:16|Up 3 days
}" ;;
  exec) case "$*" in *"ollama list"*) printf 'NAME ID SIZE MODIFIED\ngemma4:e4b abc 9GB today\nhuihui_ai/gemma-4-abliterated:E4b-qat def 6GB today\n' ;; esac ;;
esac
exit 0
STUB
  chmod +x "$HOME/bin/docker"
}
sjson() { python3 -c 'import json,sys; d=json.load(sys.stdin); print(eval(sys.argv[1], {"d": d}))' "$1"; }

@test "run.sh status --json prints exactly one JSON object with the documented top-level fields" {
  status_ws
  run bash -c 'bash "$1" status --json 2>/dev/null' _ "$UPD_RUN"
  [ "$status" -eq 0 ]
  [ "$(wc -l <<<"$output")" -eq 1 ]
  [ "$(sjson 'sorted(d)' <<<"$output")" = "['containers', 'docker', 'drift', 'health', 'ollama', 'schema', 'workspace_root']" ]
  [ "$(sjson 'd["schema"]' <<<"$output")" = "1" ]
  [ "$(sjson 'd["workspace_root"]' <<<"$output")" = "$HOME/workspace" ]
  [ "$(sjson 'd["docker"]["reachable"]' <<<"$output")" = "True" ]
}

@test "status --json lists this stack's containers with their profile, and no one else's" {
  status_ws
  run bash -c 'bash "$1" status --json 2>/dev/null' _ "$UPD_RUN"
  [ "$(sjson '[c["profile"] for c in d["containers"]]' <<<"$output")" = "['ollama', 'hermes_dashboard_with_all', 'hermes_codex']" ]
  [ "$(sjson 'sorted(d["containers"][0])' <<<"$output")" = "['image', 'name', 'profile', 'status']" ]
  [[ "$output" != *"some-other-container"* ]]
}

@test "status --json reports Ollama's models and the address it is published on" {
  status_ws
  run bash -c 'bash "$1" status --json 2>/dev/null' _ "$UPD_RUN"
  [ "$(sjson 'd["ollama"]["running"]' <<<"$output")" = "True" ]
  [ "$(sjson 'd["ollama"]["bind"]' <<<"$output")" = "127.0.0.1" ]
  [ "$(sjson 'd["ollama"]["models"]' <<<"$output")" = "['gemma4:e4b', 'huihui_ai/gemma-4-abliterated:E4b-qat']" ]
  OLLAMA_BIND=0.0.0.0 run bash -c 'bash "$1" status --json 2>/dev/null' _ "$UPD_RUN"
  [ "$(sjson 'd["ollama"]["bind"]' <<<"$output")" = "0.0.0.0" ]
}

@test "status --json stays valid JSON with nothing running and Docker unreachable" {
  status_ws
  STUB_PS="" STUB_INFO_RC=1 run bash -c 'bash "$1" status --json 2>/dev/null' _ "$UPD_RUN"
  [ "$status" -eq 0 ]
  [ "$(sjson 'd["docker"]["reachable"]' <<<"$output")" = "False" ]
  [ "$(sjson 'd["containers"]' <<<"$output")" = "[]" ]
  [ "$(sjson '(d["ollama"]["running"], d["ollama"]["models"])' <<<"$output")" = "(False, [])" ]
}

@test "status --json carries the health result, with the failing checks by name" {
  status_ws
  run bash -c 'bash "$1" status --json 2>/dev/null' _ "$UPD_RUN"
  [ "$(sjson 'd["health"]["ok"] > 50' <<<"$output")" = "True" ]
  local base; base="$(sjson 'd["health"]["failed"]' <<<"$output")"
  rm "$HOME/workspace/infrastructure/compose/docs.yaml"
  run bash -c 'bash "$1" status --json 2>/dev/null' _ "$UPD_RUN"
  [ "$(sjson 'd["health"]["failed"] > '"$base" <<<"$output")" = "True" ]
  [ "$(sjson 'any("docs.yaml" in f for f in d["health"]["failures"])' <<<"$output")" = "True" ]
}

@test "status --json reports drift only when bootstrap/setup.sh is there to compare against" {
  status_ws
  run bash -c 'bash "$1" status --json 2>/dev/null' _ "$UPD_RUN"
  [ "$(sjson 'd["drift"]["available"]' <<<"$output")" = "False" ]
  mkdir -p "$HOME/workspace/infrastructure/bootstrap"
  cp "$SETUP_SCRIPT" "$HOME/workspace/infrastructure/bootstrap/setup.sh"
  run bash -c 'bash "$1" status --json 2>/dev/null' _ "$UPD_RUN"
  [ "$(sjson '(d["drift"]["available"], d["drift"]["checked"], d["drift"]["drifted"])' <<<"$output")" = "(True, 34, 0)" ]
  echo "# edited" >> "$HOME/workspace/infrastructure/compose/dev.yaml"
  run bash -c 'bash "$1" status --json 2>/dev/null' _ "$UPD_RUN"
  [ "$(sjson 'd["drift"]["drifted"]' <<<"$output")" = "1" ]
}

@test "status changes nothing and starts nothing" {
  status_ws
  local before; before="$(cd "$HOME" && find workspace .secrets -type f -not -path '*/.git/*' -print0 | sort -z | xargs -0 sha256sum | sha256sum)"
  : > "$STUB_LOG"
  bash "$UPD_RUN" status --json >/dev/null 2>&1
  bash "$UPD_RUN" status >/dev/null 2>&1
  [ "$(cd "$HOME" && find workspace .secrets -type f -not -path '*/.git/*' -print0 | sort -z | xargs -0 sha256sum | sha256sum)" = "$before" ]
  refute_grep -qE ' (up|run|start|stop|rm|pull|build) ' "$STUB_LOG"
}

@test "plain status is a readable summary, and an unknown argument is refused" {
  status_ws
  run bash "$UPD_RUN" status
  [ "$status" -eq 0 ]
  [[ "$output" == *"== Status =="* ]]
  [[ "$output" == *"Ollama:     running, published on 127.0.0.1:11434"* ]]
  [[ "$output" == *"model: gemma4:e4b"* ]]
  [[ "$output" == *"compose-hermes_dashboard_with_all-1"* ]]
  [[ "$output" == *"Health:     "*" ok, "*" failed"* ]]
  run bash "$UPD_RUN" status --yaml
  [ "$status" -eq 1 ]
  [[ "$output" == *"Usage: run.sh status [--json]"* ]]
}

@test "status is in run.sh --help, and --help is still complete" {
  run_setup
  run bash "$HOME/workspace/infrastructure/scripts/run.sh" --help
  [[ "$output" == *"status [--json]"* ]]
  [[ "$output" == *"run.sh --project=hydrogen-sky dashboard_all"* ]]
}
