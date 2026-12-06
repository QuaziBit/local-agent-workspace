#!/usr/bin/env bash
#
# run.sh — post-setup convenience runner
#
# Lives at infrastructure/scripts/run.sh AFTER setup.sh has created
# the workspace — this script never creates anything, it only runs
# what already exists. Single source of truth for every "how do I
# start X again?" invocation: the terminal uses it directly, and
# .vscode/tasks.json calls it too, so the commands live in exactly
# one place.
#
# Usage:
#   run.sh                          interactive menu
#   run.sh <target> [project]      direct
#   run.sh dev myproject           e.g. dev container for a project
#
# Targets:
#   dev|docs|review <project>   core profiles (need a project name)
#   sandbox                     isolated scratch container
#   hermes                      ephemeral Hermes chat (Ollama tier)
#   hermes_claude               ephemeral Hermes + Claude Code delegation
#   hermes_codex                ephemeral Hermes + Codex delegation
#   hermes_all                  ephemeral Hermes + Claude Code + Codex
#   dashboard                   persistent dashboard, Ollama only
#   dashboard_claude            persistent dashboard + Claude Code
#   dashboard_codex             persistent dashboard + Codex
#   dashboard_all               persistent dashboard + Claude Code + Codex
#   models                       list models Ollama has pulled (starts
#                               the container if it isn't running)
#   pull [model]                pull a model into the local Ollama
#                               (default: gemma4:e2b if no name given)
#   ollama_down                  stop the local Ollama container
#   update <what>               update tooling, never your data. what =
#                               ollama (pull image, recreate) | hermes
#                               (pull base, rebuild its images) | claude
#                               (no-cache rebuild of every image that
#                               has Claude Code) | codex (CHECK ONLY —
#                               pinned on purpose) | all (ollama +
#                               claude + codex check; hermes is always
#                               named on its own)
#   docker_clean                 free disk: containers/images picked
#                               PER ITEM from a numbered list (not a
#                               blanket per-category y/N — that once
#                               took ollama/ollama, a real re-pull,
#                               along with cheap-to-rebuild project
#                               images in one yes); build cache and
#                               networks stay category-level; no
#                               volumes exist in this project so none
#                               are at risk either way
#   status [--json]             one summary: containers, Ollama and its
#                               models, health and drift results.
#                               --json prints it as one JSON object
#                               (notes/interfaces.md) and nothing else
#   login <claude|codex>        sign in to Claude Code or Codex: shows a
#                               link, you sign in in the browser, done.
#                               One login covers every container (they
#                               all share the same saved login)
#   auth                        are Claude Code and Codex signed in?
#                               Tests each one for real and says what
#                               to run if not
#   dashboard_auth               generate/print a dashboard basic_auth
#                               config block (terminal only — password
#                               entry isn't masked in VS Code tasks)
#   down                        stop whatever dashboard is running
#   ps                          show running workspace containers
#   health                      run scripts/health_check.sh
#   drift                       run bootstrap/setup.sh --verify
#   docker_status               which Docker backend this distro's
#                               CLI points at (Desktop shim vs native
#                               docker-ce) + migration prerequisites
#   docker_migrate              move the stack to native docker-ce
#                               (reversible; needs sudo + network)
#   docker_revert               back to the Docker Desktop backend
#                               (stops the native service, uninstalls
#                               nothing — see migrate_docker_backend.sh)
#   bootstrap                   re-run bootstrap/setup.sh (idempotent —
#                               "exists, skipping" on a healthy tree)
#   upgrade [--dry-run]         bring generated files up to the
#                               setup.sh in bootstrap/: untouched files
#                               are replaced (old one kept as .bak),
#                               files you edited are left alone and get
#                               a .new beside them. --dry-run prints
#                               the plan and changes nothing
#   test                        run the bats regression suite
#                               (bootstrap/setup.bats)
#   check_all                   health + drift + test in sequence —
#                               the local stand-in for CI; stops at
#                               the first failure
#
# Flags:
#   -r | --remote-ollama   don't include ollama.yaml (config.yaml
#                          points at a remote Ollama, e.g. a desktop
#                          GPU over the LAN). Default is to include
#                          it — matches the current local-GPU setup.
#   --project=<name>       mount a real project (read-write, at
#                          /workspace) into ANY Hermes chat or
#                          dashboard profile — hermes, hermes_claude,
#                          hermes_codex, hermes_all, dashboard,
#                          dashboard_claude, dashboard_codex,
#                          dashboard_all. Delegation calls still need
#                          workdir=/workspace explicitly (Hermes's
#                          terminal tool doesn't reliably pick up the
#                          container's own default workdir) — see
#                          delegation_phrasing.md.
#                          e.g. run.sh --project=hydrogen-sky hermes_all
#                               run.sh --project=hydrogen-sky dashboard_all

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
INFRA="$(dirname "$SCRIPT_DIR")"
COMPOSE_DIR="$INFRA/compose"
ENV_FILE="../workspace.env"          # relative to COMPOSE_DIR, as documented
SECRETS_DIR="$HOME/.secrets"
PROJECTS_DIR="$(dirname "$INFRA")/projects"

[ -d "$COMPOSE_DIR" ] || { echo "compose/ not found at $COMPOSE_DIR — run setup.sh first."; exit 1; }

WITH_OLLAMA=1
HERMES_PROJECT=""
ARGS=()
for a in "$@"; do
  case "$a" in
    -r|--remote-ollama) WITH_OLLAMA=0 ;;
    --project=*) export HERMES_PROJECT="${a#--project=}" ;;
    -h|--help) sed -n '2,106p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//'; exit 0 ;;
    *) ARGS+=("$a") ;;
  esac
done
set -- "${ARGS[@]+"${ARGS[@]}"}"

TARGET="${1:-}"
PROJECT_ARG="${2:-}"

if [ -n "$HERMES_PROJECT" ] && [ ! -d "$PROJECTS_DIR/$HERMES_PROJECT" ]; then
  echo "No such project dir: $PROJECTS_DIR/$HERMES_PROJECT"
  echo "Available projects:"
  ls -1 "$PROJECTS_DIR" 2>/dev/null | sed 's/^/  /' || true
  exit 1
fi

ollama_bind() {
  # The address Ollama's port 11434 is published on. Same precedence
  # compose itself applies: the shell environment first, then
  # workspace.env, then the loopback default written in ollama.yaml.
  local v="${OLLAMA_BIND:-}"
  if [ -z "$v" ] && [ -f "$INFRA/workspace.env" ]; then
    v="$(sed -n 's/^[[:space:]]*OLLAMA_BIND=//p' "$INFRA/workspace.env" | tail -n 1 | tr -d '"'"'"'[:space:]')"
  fi
  echo "${v:-127.0.0.1}"
}

OLLAMA_BIND_CHECKED=0
ollama_bind_check() {
  # Called from compose() whenever a launch includes ollama.yaml.
  # Refuses a value docker cannot publish on (it would otherwise fail
  # with an unrelated-looking compose error), and says so out loud
  # when the port is open beyond this machine. Once per invocation,
  # on stderr so captured output stays clean.
  [ "$OLLAMA_BIND_CHECKED" = "1" ] && return 0
  OLLAMA_BIND_CHECKED=1
  local b; b="$(ollama_bind)"
  if ! [[ "$b" =~ ^[0-9]{1,3}(\.[0-9]{1,3}){3}$ ]]; then
    echo "OLLAMA_BIND=\"$b\" is not an IPv4 address." >&2
    echo "Use 127.0.0.1 (this machine only, the default) or 0.0.0.0 (serve the LAN)," >&2
    echo "in $INFRA/workspace.env or the shell environment. Nothing was started." >&2
    exit 1
  fi
  case "$b" in
    127.*) ;;
    *)
      echo "WARNING: Ollama is published on $b:11434 (OLLAMA_BIND), not only on this machine." >&2
      echo "         Any machine that can reach that address can use the models, with no login." >&2
      echo "         Remove OLLAMA_BIND from workspace.env to go back to 127.0.0.1, then" >&2
      echo "         run.sh ollama_down and start again." >&2
      ;;
  esac
}

compose() {
  # Always run from compose/, always with the manifest — the two
  # things everyone forgets when typing by hand.
  # Every launch that includes ollama.yaml passes the binding check
  # first, whichever target it came from (chat profiles, dashboards,
  # models, pull, update).
  case " $* " in
    *" ollama.yaml "*)
      case " $* " in *" up "*|*" run "*) ollama_bind_check ;; esac ;;
  esac
  ( cd "$COMPOSE_DIR" && docker compose --env-file "$ENV_FILE" "$@" )
}

ensure_ollama() {
  # `docker compose run` starts ONLY the named service plus its
  # depends_on — and depends_on was deliberately REMOVED from every
  # Hermes profile (remote-Ollama support). So in local mode the
  # ollama service must be brought up explicitly first, or Hermes
  # launches with no backend (ctx --). Finding #2 test
  # run. Idempotent: if ollama is already up, this is a no-op.
  # Dashboards don't need the "start ollama" half — `up -d` on
  # merged files starts all services anyway — but DO still need
  # ensure_model below, called separately after their own `up -d`.
  if [ "$WITH_OLLAMA" = "1" ]; then
    compose -f ollama.yaml up -d ollama
    ensure_model
  fi
}

ensure_model() {
  # Added so "pick a profile, it just works" is actually
  # true end to end — no separate `run.sh pull` step needed first.
  # LOCAL MODE ONLY: the desktop's own models are a different
  # machine's concern, managed independently (already confirmed
  # populated — see local_models.md); nothing to pull there from
  # here. `ollama pull` on an already-current model is a fast local
  # layer check, not a re-download, so this is cheap even when the
  # model's already present. Best-effort: a pull failure here
  # shouldn't block the actual launch, which will surface its own
  # clearer error if something's genuinely wrong.
  if [ "$WITH_OLLAMA" = "1" ]; then
    compose -f ollama.yaml exec -T ollama ollama pull gemma4:e2b >/dev/null 2>&1 || true
  fi
}

ollama_flag() {
  # Hermes profiles pair with ollama.yaml so the "ollama" hostname
  # resolves — unless config.yaml points at a remote instance.
  if [ "$WITH_OLLAMA" = "1" ]; then echo "-f ollama.yaml"; else echo ""; fi
}

project_mount_args() {
  # Mounts a project into a Hermes profile at runtime via `docker
  # compose run`'s own -v/-w flags — deliberately NOT a compose YAML
  # fragment. hermes/hermes_claude/hermes_codex/hermes_all are four
  # DIFFERENTLY-NAMED services (that's how the profile matrix keeps
  # them separate), so a single fragment file can't merge a volume
  # into whichever one happens to be running. `run`'s own -v/-w
  # apply to whatever service name is actually invoked, no matter
  # which — so no new file is needed for this. Read-write, fixed
  # path (/workspace, matching dev.yaml's own convention) regardless
  # of project name, so delegation phrasing never has to change.
  [ -n "$HERMES_PROJECT" ] || return 0
  echo "-v ${PROJECTS_DIR}/${HERMES_PROJECT}:/workspace -w /workspace"
}

dashboard_project_flag() {
  # The dashboard equivalent of project_mount_args() — but dashboards
  # use `up -d`, which doesn't take run-time -v/-w overrides the way
  # `run` does, so this genuinely needs a compose fragment. UNLIKE
  # the ephemeral profiles, each dashboard variant has exactly ONE
  # service name per file — so a fragment CAN target it directly.
  # One fragment per dashboard, not one shared file: a shared file
  # listing all four dashboard service names would make compose
  # treat the OTHER three (not actually being launched) as new,
  # incomplete standalone services with no image/build — `up -d`
  # would then try to start those broken phantoms too. $1 is the
  # base service/file name, e.g. hermes_dashboard_with_all.
  [ -n "$HERMES_PROJECT" ] || { echo ""; return; }
  echo "-f ${1}_project.yaml"
}

need_project() {
  # dev/docs/review are parameterized by ${PROJECT}. Validate BEFORE
  # docker runs, with real error messages instead of compose's
  # variable-interpolation noise.
  local for_target="$1"
  if [ -z "$PROJECT_ARG" ]; then
    echo "Available projects:"
    ls -1 "$PROJECTS_DIR" 2>/dev/null | sed 's/^/  /' || true
    read -r -p "Project name for '$for_target': " PROJECT_ARG
  fi
  [ -n "$PROJECT_ARG" ] || { echo "No project given."; exit 1; }
  [ -d "$PROJECTS_DIR/$PROJECT_ARG" ] \
    || { echo "No such project dir: $PROJECTS_DIR/$PROJECT_ARG"; exit 1; }
  if [ "$for_target" = "dev" ] && [ ! -f "$SECRETS_DIR/$PROJECT_ARG.env" ]; then
    echo "dev.yaml declares env_file \$SECRETS_DIR/$PROJECT_ARG.env and it doesn't exist."
    echo "Create it first (empty is fine):  touch $SECRETS_DIR/$PROJECT_ARG.env"
    exit 1
  fi
  export PROJECT="$PROJECT_ARG"
}

port_9119_owner() {
  docker ps --filter "publish=9119" --format '{{.Names}}' 2>/dev/null | head -1
}

guard_one_hermes() {
  # Hermes (0.22 and later) runs every chat through a gateway process
  # and records the running gateway in its home folder, which all
  # profiles share (~/.secrets/hermes-home). A chat profile started
  # while a dashboard is up finds that record, cannot reach the
  # dashboard's gateway from its own container, and exits with
  # "Gateway connection failed; no local fallback" — an error that
  # says nothing about the cause. Seen on Hermes v0.23.4: fails with
  # dashboard_all running, starts normally once it is stopped. Say so
  # before launching. HERMES_ALLOW_PARALLEL=1 skips the check, for the
  # day upstream changes this.
  [ "${HERMES_ALLOW_PARALLEL:-0}" = "1" ] && return 0
  local running
  running="$(docker ps --format '{{.Names}}' 2>/dev/null | grep '^compose-hermes_dashboard' | head -n 1 || true)"
  [ -n "$running" ] || return 0
  echo "A Hermes dashboard is already running: $running"
  echo "This Hermes version runs one Hermes at a time: a chat profile started now"
  echo "fails with \"Gateway connection failed; no local fallback\"."
  echo "Either use the dashboard, or stop it first:  run.sh down"
  echo "(To try anyway: HERMES_ALLOW_PARALLEL=1 run.sh $1)"
  exit 1
}

guard_9119() {
  # hermes_dashboard.yaml and hermes_dashboard-with-*.yaml all claim
  # 127.0.0.1:9119 — only one can run. Detect and offer the swap
  # instead of letting docker fail with a bind error.
  local wanted="$1" owner; owner="$(port_9119_owner)"
  if [ -n "$owner" ] && [ "$owner" != "$wanted" ]; then
    echo "Port 9119 is held by: $owner"
    read -r -p "Stop it and start $wanted instead? [y/N] " yn
    case "$yn" in
      y|Y) docker stop "$owner" >/dev/null && echo "  stopped $owner" ;;
      *) echo "Leaving $owner running. Aborted."; exit 1 ;;
    esac
  fi
}

# --- update: refresh the tools, never the data --------------------
# Ollama models live under models/ and Claude/Codex logins under
# ~/.secrets, both outside every image, so nothing here touches them.
# Image tags follow compose's naming: <project>-<service>, and the
# compose project here is the folder name "compose".

_img_id() {
  docker image inspect --format '{{.Id}}' "$1" 2>/dev/null || true
}

_rebuild_images() {
  # $1 = build context, $2 = extra `docker build` flags, rest = image
  # tags to refresh. Only tags that already exist on this machine are
  # rebuilt — nothing the user never built gets built behind their back.
  local ctx="$1" flags="$2" tag existing=() targs=()
  shift 2
  for tag in "$@"; do
    [ -n "$(_img_id "$tag")" ] && existing+=("$tag")
  done
  [ "${#existing[@]}" -gt 0 ] || { echo "  nothing built from $(basename "$ctx") on this machine — skipped"; return 0; }
  for tag in "${existing[@]}"; do targs+=(-t "$tag"); done
  echo "  rebuilding: ${existing[*]}"
  # shellcheck disable=SC2086
  docker build $flags "${targs[@]}" "$ctx" || { echo "  FAILED: build of $(basename "$ctx")"; return 1; }
}

# ── Status (run.sh status [--json]) ──────────────────────────────────
# One summary for a person, or one JSON object for a UI. Fields are
# only ever added, never renamed (notes/interfaces.md). It reads and
# reports; it starts, stops and changes nothing.
json_str() {
  local s="$1"
  s="${s//\\/\\\\}"; s="${s//\"/\\\"}"
  s="${s//$'\n'/\\n}"; s="${s//$'\t'/\\t}"; s="${s//$'\r'/\\r}"
  s="$(printf '%s' "$s" | LC_ALL=C tr -d '\000-\037')"
  printf '"%s"' "$s"
}
json_list() {  # newline-separated text -> JSON array of strings
  local line first=1
  printf '['
  if [ -n "$1" ]; then
    while IFS= read -r line; do
      [ -n "$line" ] || continue
      [ "$first" = "1" ] || printf ','
      first=0
      json_str "$line"
    done <<< "$1"
  fi
  printf ']'
}
do_status() {
  local as_json=0
  case "${1:-}" in
    "") ;;
    --json) as_json=1 ;;
    *) echo "Usage: run.sh status [--json]"; return 1 ;;
  esac
  local root reachable=false rows ollama_running=false models="" bind
  root="$(dirname "$INFRA")"
  if timeout 10 docker info >/dev/null 2>&1; then reachable=true; fi
  rows="$(docker ps --format '{{.Names}}|{{.Image}}|{{.Status}}' 2>/dev/null | grep '^compose-' || true)"
  if grep -q '^compose-ollama-1|' <<< "$rows"; then
    ollama_running=true
    models="$(docker exec compose-ollama-1 ollama list 2>/dev/null | awk 'NR > 1 && $1 != "" { print $1 }' || true)"
  fi
  bind="$(ollama_bind)"

  local h_out h_ok h_failed h_failures
  h_out="$(bash "$INFRA/scripts/health_check.sh" 2>&1 || true)"
  h_ok="$(grep -c '^  OK  ' <<< "$h_out" || true)"
  h_failures="$(grep '^  FAIL  ' <<< "$h_out" | sed 's/^  FAIL  //' || true)"
  h_failed="$(grep -c '^  FAIL  ' <<< "$h_out" || true)"

  local d_available=false d_checked=0 d_drifted=0 d_line
  if [ -f "$INFRA/bootstrap/setup.sh" ]; then
    d_line="$(bash "$INFRA/bootstrap/setup.sh" --verify 2>&1 | grep '^== Verify: ' | tail -n 1 || true)"
    if [[ "$d_line" =~ ^==\ Verify:\ ([0-9]+)\ embedded\ files\ checked,\ ([0-9]+)\ drifted ]]; then
      d_available=true; d_checked="${BASH_REMATCH[1]}"; d_drifted="${BASH_REMATCH[2]}"
    fi
  fi

  if [ "$as_json" = "1" ]; then
    local first=1 name image st profile
    printf '{"schema":1,"workspace_root":%s,"docker":{"reachable":%s},"containers":[' "$(json_str "$root")" "$reachable"
    while IFS='|' read -r name image st; do
      [ -n "$name" ] || continue
      profile="${name#compose-}"; profile="${profile%-run-*}"; profile="${profile%-[0-9]*}"
      [ "$first" = "1" ] || printf ','
      first=0
      printf '{"name":%s,"profile":%s,"image":%s,"status":%s}' \
        "$(json_str "$name")" "$(json_str "$profile")" "$(json_str "$image")" "$(json_str "$st")"
    done <<< "$rows"
    printf '],"ollama":{"running":%s,"bind":%s,"models":%s}' "$ollama_running" "$(json_str "$bind")" "$(json_list "$models")"
    printf ',"health":{"ok":%s,"failed":%s,"failures":%s}' "${h_ok:-0}" "${h_failed:-0}" "$(json_list "$h_failures")"
    printf ',"drift":{"available":%s,"checked":%s,"drifted":%s}}\n' "$d_available" "$d_checked" "$d_drifted"
    return 0
  fi

  echo "== Status =="
  echo "Workspace:  $root"
  if [ "$reachable" = "true" ]; then echo "Docker:     reachable"; else echo "Docker:     NOT reachable"; fi
  echo "Containers:"
  if [ -n "$rows" ]; then
    while IFS='|' read -r name image st; do
      [ -n "$name" ] && printf '  %-44s %s\n' "$name" "$st"
    done <<< "$rows"
  else
    echo "  (none running)"
  fi
  if [ "$ollama_running" = "true" ]; then
    echo "Ollama:     running, published on $bind:11434"
    if [ -n "$models" ]; then echo "$models" | sed 's/^/  model: /'; else echo "  (no models pulled)"; fi
  else
    echo "Ollama:     not running"
  fi
  echo "Health:     ${h_ok:-0} ok, ${h_failed:-0} failed"
  [ -z "$h_failures" ] || echo "$h_failures" | sed 's/^/  FAIL: /'
  if [ "$d_available" = "true" ]; then
    echo "Drift:      $d_checked generated files checked, $d_drifted differ from setup.sh"
  else
    echo "Drift:      not checked (no setup.sh in $INFRA/bootstrap/)"
  fi
}

# ── Sign-in (run.sh login / run.sh auth) ─────────────────────────────
# Claude Code and Codex keep their logins under ~/.secrets, which every
# container mounts, so signing in once (in the sandbox image, which
# needs nothing else to be running) covers all of them. These two
# targets replace the long `docker exec -u 1000 -e HOME=...` lines.
AUTH_FAILED=0
_auth_claude() {
  # A real one-word request is the only honest test: a saved login can
  # look fine locally and still be refused by the server (expired and
  # not renewable). timeout, because claude -p waits forever offline.
  local out rc
  out="$(compose -f sandbox.yaml run --rm -T sandbox timeout 90 claude -p "Reply with the single word OK" 2>&1)" && rc=0 || rc=$?
  if [ "$rc" -eq 0 ]; then
    echo "  OK    Claude Code: signed in (answered a test request)"
  elif [ "$rc" -eq 124 ]; then
    AUTH_FAILED=1
    echo "  FAIL  Claude Code: no answer in 90 seconds (network, not sign-in?)"
  else
    AUTH_FAILED=1
    echo "  FAIL  Claude Code: $(printf '%s\n' "$out" | grep -v '^[[:space:]]*$' | tail -n 1)"
    echo "        fix: run.sh login claude"
  fi
}
_auth_codex() {
  local out rc
  out="$(compose -f sandbox.yaml run --rm -T sandbox codex login status 2>&1)" && rc=0 || rc=$?
  if [ "$rc" -eq 0 ]; then
    echo "  OK    Codex: a login is saved (not tested with a real request)"
  else
    AUTH_FAILED=1
    echo "  FAIL  Codex: $(printf '%s\n' "$out" | grep -v '^[[:space:]]*$' | tail -n 1)"
    echo "        fix: run.sh login codex"
  fi
}
_auth_running_hermes() {
  # A Hermes container that was already running can still be refused
  # after a fresh login (it holds its own view of the saved login).
  # Test Claude inside each one, as the user Hermes itself runs as.
  local c
  while IFS= read -r c; do
    [ -n "$c" ] || continue
    docker exec "$c" sh -c 'command -v claude' >/dev/null 2>&1 || continue
    if docker exec -u 1000 -e HOME=/opt/data/home "$c" timeout 90 claude -p "Reply with the single word OK" >/dev/null 2>&1; then
      echo "  OK    $c: Claude Code works in this running container"
    else
      AUTH_FAILED=1
      echo "  FAIL  $c: Claude Code is still refused in this running container"
      echo "        fix: run.sh down, then start it again"
    fi
  done < <(docker ps --format '{{.Names}}' 2>/dev/null | grep '^compose-hermes' || true)
}

_disk_check() {
  # A no-cache rebuild of the agent images needs several GB of free
  # space where Docker keeps its data, and a build that runs out
  # half-way fails with errors that do not mention disk space. Warn
  # first; never block (the user may know better), never clean
  # anything on its own.
  local need="${UPDATE_MIN_FREE_GB:-10}" root avail
  root="$(docker info --format '{{.DockerRootDir}}' 2>/dev/null || true)"
  if [ -z "$root" ] || [ ! -d "$root" ]; then
    echo "  (free disk space not checked: Docker's data folder is not visible from here)"
    return 0
  fi
  avail="$(df -Pk "$root" 2>/dev/null | awk 'NR==2 { print int($4 / 1048576) }')"
  case "$avail" in ''|*[!0-9]*) echo "  (free disk space not checked: could not read it for $root)"; return 0 ;; esac
  if [ "$avail" -lt "$need" ]; then
    echo "  WARNING: only ${avail} GB free where Docker keeps its data ($root);"
    echo "           a rebuild can need ${need} GB or more and may fail half-way."
    echo "           Free space first with: run.sh docker_clean"
  else
    echo "  disk: ${avail} GB free for Docker ($root)"
  fi
}

_warn_running_old() {
  local running
  running="$(docker ps --format '{{.Names}}' 2>/dev/null | grep -E '^compose-(hermes|dev|docs|review|sandbox)' || true)"
  [ -z "$running" ] && return 0
  echo
  echo "Still running on the OLD image (stop and relaunch to pick up the new one):"
  echo "$running" | sed 's/^/  /'
  echo "  e.g. run.sh down, then your usual dashboard/hermes target"
}

update_ollama() {
  local before after
  echo "== Ollama =="
  before="$(_img_id ollama/ollama)"
  compose -f ollama.yaml pull ollama
  after="$(_img_id ollama/ollama)"
  if docker ps --format '{{.Names}}' | grep -qx compose-ollama-1; then
    compose -f ollama.yaml up -d ollama >/dev/null
    echo "  running: $(docker exec compose-ollama-1 ollama --version 2>&1 | tail -1)"
    echo "  models kept: $(docker exec compose-ollama-1 ollama list 2>/dev/null | tail -n +2 | wc -l) pulled"
  else
    echo "  (container not running — the new image is used on its next start)"
  fi
  if [ "$before" = "$after" ]; then echo "  already current"; else echo "  updated"; fi
}

update_hermes() {
  local before after
  echo "== Hermes (base image + the images built on it) =="
  before="$(_img_id nousresearch/hermes-agent)"
  docker pull nousresearch/hermes-agent
  after="$(_img_id nousresearch/hermes-agent)"
  if [ "$before" = "$after" ]; then
    echo "  base image already current — nothing to rebuild"
    return 0
  fi
  echo "  base image updated — rebuilding the images built on it"
  _disk_check
  _rebuild_images "$INFRA/docker/hermes_claude" "" compose-hermes_claude compose-hermes_dashboard_with_claude || return 1
  _rebuild_images "$INFRA/docker/hermes_codex"  "" compose-hermes_codex  compose-hermes_dashboard_with_codex  || return 1
  _rebuild_images "$INFRA/docker/hermes_all"    "" compose-hermes_all    compose-hermes_dashboard_with_all    || return 1
  echo "  upstream :latest can break the build or delegation — run"
  echo "  scripts/smoke_test.sh against a relaunched container to confirm."
}

update_claude() {
  local img v
  echo "== Claude Code (no-cache rebuild — a cached build would keep the old version) =="
  # No --pull on purpose: this refreshes Claude Code only, not the
  # Hermes base image (that is `update hermes`).
  _disk_check
  _rebuild_images "$INFRA/docker/agent"         "--no-cache" compose-dev compose-docs compose-review compose-sandbox || return 1
  _rebuild_images "$INFRA/docker/hermes_claude" "--no-cache" compose-hermes_claude compose-hermes_dashboard_with_claude || return 1
  _rebuild_images "$INFRA/docker/hermes_all"    "--no-cache" compose-hermes_all compose-hermes_dashboard_with_all || return 1
  for img in compose-sandbox compose-hermes_claude compose-hermes_all; do
    if [ -n "$(_img_id "$img")" ]; then
      v="$(docker run --rm --entrypoint claude "$img" --version 2>/dev/null | head -1 || true)"
      echo "  claude in $img: ${v:-unknown}"
      break
    fi
  done
}

update_codex() {
  local pins latest
  echo "== Codex (check only — pinned on purpose, never changed by this command) =="
  pins="$(grep -rhoE 'CODEX_VERSION=rust-v[0-9][0-9.]*|@openai/codex@[0-9][0-9.]*' "$INFRA/docker" 2>/dev/null | sed -E 's/.*[v@]//' | sort -u | tr '\n' ' ' || true)"
  latest="$(curl -fsS -m 10 https://api.github.com/repos/openai/codex/releases/latest 2>/dev/null \
    | grep -m1 '"tag_name"' | sed -E 's/.*"tag_name"[^"]*"([^"]*)".*/\1/; s/^rust-v//' || true)"
  pins="${pins% }"
  echo "  pinned in the images: ${pins:-not found}"
  echo "  latest release:       ${latest:-could not reach GitHub}"
  if [ -n "$latest" ] && [ "$pins" = "$latest" ]; then
    echo "  up to date"
    return 0
  fi
  echo
  echo "  To bump deliberately (the pin exists because of the sandbox and"
  echo "  code-mode-host problems — retest delegation after any change):"
  echo "    1. edit the version in docker/agent/Dockerfile (@openai/codex@X)"
  echo "       and docker/hermes_codex + docker/hermes_all (ARG CODEX_VERSION=rust-vX)"
  echo "    2. rebuild:  docker compose -f hermes_codex.yaml build hermes_codex"
  echo "       (and hermes_all.yaml / the agent images the same way)"
  echo "    3. bump the 0.147.0 check in smoke_test.sh and the pin in setup.sh,"
  echo "       then run smoke_test.sh against a relaunched container"
}

do_update() {
  case "${1:-}" in
    ollama) update_ollama ;;
    hermes) update_hermes; _warn_running_old ;;
    claude) update_claude; _warn_running_old ;;
    codex)  update_codex ;;
    all)
      update_ollama; echo
      update_claude; echo
      update_codex
      echo
      echo "(hermes is not part of 'all' — it is the riskiest update, so name it:"
      echo " run.sh update hermes)"
      _warn_running_old
      ;;
    *)
      echo "Usage: run.sh update <ollama|hermes|claude|codex|all>"
      echo "  ollama  pull the image, recreate the container (models kept)"
      echo "  hermes  pull the base image, rebuild the images built on it"
      echo "  claude  no-cache rebuild of every image that has Claude Code"
      echo "  codex   check only: pinned vs latest, plus the bump steps"
      echo "  all     ollama + claude + codex check (not hermes)"
      return 1
      ;;
  esac
}

run_target() {
  if [ -n "$HERMES_PROJECT" ]; then
    case "$1" in
      hermes|hermes_claude|hermes_codex|hermes_all) : ;;             # supported (-v/-w)
      dashboard|dashboard_claude|dashboard_codex|dashboard_all) : ;; # supported (compose fragment)
      *)
        echo "--project=$HERMES_PROJECT has no effect on '$1' — only"
        echo "the Hermes chat/dashboard profiles support a project mount:"
        echo "hermes, hermes_claude, hermes_codex, hermes_all,"
        echo "dashboard, dashboard_claude, dashboard_codex, dashboard_all."
        exit 1
        ;;
    esac
  fi
  case "$1" in
    dev|docs|review)
      need_project "$1"
      compose -f "$1.yaml" run --rm "$1"
      ;;
    sandbox)
      compose -f sandbox.yaml run --rm sandbox
      ;;
    hermes)
      guard_one_hermes "$1"
      ensure_ollama
      # shellcheck disable=SC2046
      compose $(ollama_flag) -f hermes.yaml run --rm $(project_mount_args) hermes
      ;;
    hermes_claude)
      guard_one_hermes "$1"
      ensure_ollama
      # shellcheck disable=SC2046
      compose $(ollama_flag) -f hermes_claude.yaml run --rm $(project_mount_args) hermes_claude
      ;;
    hermes_codex)
      # Confirmed working (features.md, "Supervisor
      # agent"). Two things to remember when delegating from inside
      # the session: (1) codex exec, not -p, and pty=true is
      # required; (2) wrap multi-command shell calls in
      # bash -c "cmd1 && cmd2" — Hermes's terminal tool errors
      # (exit 126) on a raw top-level && chain, unrelated to Codex.
      guard_one_hermes "$1"
      ensure_ollama
      # shellcheck disable=SC2046
      compose $(ollama_flag) -f hermes_codex.yaml run --rm $(project_mount_args) hermes_codex
      ;;
    hermes_all)
      # Confirmed working three interleaved delegation
      # calls in one continuous session (claude, codex, claude again)
      # all returned clean with no login prompt and no cross-provider
      # interference — the one risk individual per-provider testing
      # couldn't have caught.
      guard_one_hermes "$1"
      ensure_ollama
      # shellcheck disable=SC2046
      compose $(ollama_flag) -f hermes_all.yaml run --rm $(project_mount_args) hermes_all
      ;;
    dashboard)
      guard_9119 "compose-hermes_dashboard-1"
      # shellcheck disable=SC2046
      compose $(ollama_flag) -f hermes_dashboard.yaml $(dashboard_project_flag hermes_dashboard) up -d
      ensure_model
      echo "Dashboard: http://127.0.0.1:9119"
      ;;
    dashboard_claude)
      guard_9119 "compose-hermes_dashboard_with_claude-1"
      # shellcheck disable=SC2046
      compose $(ollama_flag) -f hermes_dashboard_with_claude.yaml $(dashboard_project_flag hermes_dashboard_with_claude) up -d
      ensure_model
      echo "Dashboard (with Claude Code delegation): http://127.0.0.1:9119"
      ;;
    dashboard_codex)
      # Confirmed working real delegation through the
      # persistent gateway returned CODEX DASHBOARD OK, no login
      # prompt. Same delegation recipe as hermes_codex (codex exec,
      # pty=true, bash -c wrapping for && chains — see that target's
      # comments above).
      guard_9119 "compose-hermes_dashboard_with_codex-1"
      # shellcheck disable=SC2046
      compose $(ollama_flag) -f hermes_dashboard_with_codex.yaml $(dashboard_project_flag hermes_dashboard_with_codex) up -d
      ensure_model
      echo "Dashboard (with Codex delegation): http://127.0.0.1:9119"
      ;;
    dashboard_all)
      # Confirmed working three interleaved delegation
      # calls (claude, codex, claude again) through the persistent
      # gateway, reached remotely via the native Win11 app, all
      # returned clean with no login prompt and no cross-provider
      # interference. Both halves of the supervisor-agent idea —
      # ephemeral and dashboard, single-provider and combined — are
      # now proven end to end.
      guard_9119 "compose-hermes_dashboard_with_all-1"
      # shellcheck disable=SC2046
      compose $(ollama_flag) -f hermes_dashboard_with_all.yaml $(dashboard_project_flag hermes_dashboard_with_all) up -d
      ensure_model
      echo "Dashboard (with Claude Code + Codex delegation): http://127.0.0.1:9119"
      ;;
    down)
      local owner; owner="$(port_9119_owner)"
      if [ -n "$owner" ]; then
        docker stop "$owner" >/dev/null && echo "stopped: $owner"
      else
        echo "No dashboard holding port 9119."
      fi
      ;;
    ollama_down)
      if docker ps --format '{{.Names}}' | grep -qx compose-ollama-1; then
        docker stop compose-ollama-1 >/dev/null && echo "stopped: compose-ollama-1"
      else
        echo "Ollama isn't running."
      fi
      ;;
    docker_clean)
      # Destructive — confirmation required PER ITEM for containers
      # and images (not just per-category): a category-wide "remove
      # unused images? [y/N]" once took ollama/ollama — a 6GB image
      # that re-pulls from the registry rather than rebuilding from
      # cache — along with the project's own small, cheap images in
      # the same yes, with no way to keep one and drop the rest.
      # Build cache and networks stay category-level: build cache
      # has no per-item concept (opaque layers, not named things a
      # user would recognize), and networks already gets an
      # automatic safety net below instead of manual selection.
      # Nothing here touches volumes — this project uses only bind
      # mounts,
      # confirmed zero Docker volumes throughout, so there's nothing
      # volume-related to offer either way. Rebuilding this project's
      # images afterward is a normal --no-cache rebuild, not a
      # disaster recovery — same as setting up on a fresh machine.
      # Matches the manual cleanup sequence already proven to work
      # well: container/image/builder/network prune, run separately
      # rather than one opaque `system prune -a` so each step's
      # effect is visible AND individually skippable.
      echo "Current Docker disk usage:"
      docker system df
      echo
      did_something=0

      # Per-item selection (not per-category), for containers and
      # images: a category-wide "remove unused images? [y/N]" once
      # took ollama/ollama (a 6GB re-pull, not a cheap rebuild)
      # along with the project's own small, cheap-to-rebuild images
      # in the same yes — there was no way to keep one and drop the
      # rest. Numbered list + pick which ones; blank/Enter skips the
      # whole category, exactly like before.

      echo "== Stopped containers =="
      mapfile -t dc_c_list < <(docker ps -a --filter status=exited --filter status=created \
        --format '{{.Names}}|{{.Image}}|{{.Size}}')
      if [ "${#dc_c_list[@]}" -eq 0 ]; then
        echo "  (none — nothing to remove)"
      else
        i=1
        for entry in "${dc_c_list[@]}"; do
          name="${entry%%|*}"; rest="${entry#*|}"; img="${rest%%|*}"; sz="${rest##*|}"
          printf "  %2d) %-30s %-35s %s\n" "$i" "$name" "$img" "$sz"
          i=$((i + 1))
        done
        read -r -p "Remove which? (numbers, 'all', or blank to skip): " dc_c_sel
        dc_c_sel="${dc_c_sel//,/ }"
        if [ "$dc_c_sel" = "all" ]; then
          docker container prune -f; did_something=1
        elif [ -n "$dc_c_sel" ]; then
          for n in $dc_c_sel; do
            idx=$((n - 1))
            if [ "$idx" -ge 0 ] && [ "$idx" -lt "${#dc_c_list[@]}" ]; then
              name="${dc_c_list[$idx]%%|*}"
              docker rm "$name" | sed 's/^/    removed: /'
              did_something=1
            else
              echo "  skipped invalid selection: $n"
            fi
          done
        else
          echo "  skipped: containers"
        fi
      fi
      echo

      echo "== Unused images =="
      echo "  (only images NOT backing any container, running or"
      echo "   stopped — this project's own hermes/agent/sandbox builds"
      echo "   included if none of their containers currently exist;"
      echo "   they rebuild on next launch from cached layers, just"
      echo "   slower. ollama/ollama does NOT rebuild from cache the"
      echo "   same way — removing it means a real multi-GB re-pull.)"
      mapfile -t dc_used_ids < <(docker ps -aq | xargs -r docker inspect --format '{{.Image}}' 2>/dev/null | sort -u)
      mapfile -t dc_img_list < <(docker images --format '{{.ID}}|{{.Repository}}:{{.Tag}}|{{.Size}}')
      dc_unused=()
      for entry in "${dc_img_list[@]}"; do
        id="${entry%%|*}"
        used=0
        for u in "${dc_used_ids[@]}"; do
          [ "$id" = "$u" ] && used=1 && break
        done
        [ "$used" -eq 0 ] && dc_unused+=("$entry")
      done
      if [ "${#dc_unused[@]}" -eq 0 ]; then
        echo "  (none — nothing to remove)"
      else
        i=1
        for entry in "${dc_unused[@]}"; do
          rest="${entry#*|}"; name="${rest%%|*}"; sz="${rest##*|}"
          printf "  %2d) %-45s %s\n" "$i" "$name" "$sz"
          i=$((i + 1))
        done
        read -r -p "Remove which? (numbers, 'all', or blank to skip): " dc_i_sel
        dc_i_sel="${dc_i_sel//,/ }"
        if [ "$dc_i_sel" = "all" ]; then
          for entry in "${dc_unused[@]}"; do
            rest="${entry#*|}"; name="${rest%%|*}"
            docker rmi "$name" | sed 's/^/    removed: /'
          done
          did_something=1
        elif [ -n "$dc_i_sel" ]; then
          for n in $dc_i_sel; do
            idx=$((n - 1))
            if [ "$idx" -ge 0 ] && [ "$idx" -lt "${#dc_unused[@]}" ]; then
              rest="${dc_unused[$idx]#*|}"; name="${rest%%|*}"
              docker rmi "$name" | sed 's/^/    removed: /'
              did_something=1
            else
              echo "  skipped invalid selection: $n"
            fi
          done
        else
          echo "  skipped: images"
        fi
      fi
      echo

      echo "== Build cache =="
      docker system df | grep -E "TYPE|Build Cache"
      echo "  (frees the most space; next build of anything starts from"
      echo "   scratch — no cached layers left to reuse)"
      read -r -p "Remove ALL build cache? [y/N] " dc_builder
      case "$dc_builder" in
        y|Y) docker builder prune -a -f; did_something=1 ;;
        *) echo "  skipped: build cache" ;;
      esac
      echo

      echo "== Unused networks =="
      # Footgun fix: network prune only spares networks with a
      # RUNNING container attached — a stopped/orphaned compose-*
      # container left pointing at a network still gets that network
      # deleted out from under it, and the next `up` fails with
      # "failed to set up container networking: network ... not
      # found" (hit for real). Since every container here is
      # disposable (all state lives in bind mounts), the safe fix is
      # to clear stale compose-* containers FIRST, not to skip the
      # network prune.
      stale_compose=$(docker ps -aq --filter name=compose- --filter status=exited)
      if [ -n "$stale_compose" ]; then
        echo "  Found stopped compose-* container(s) that could be"
        echo "  stranded by a network prune — removing them first"
        echo "  (safe: no data lives in containers, only bind mounts):"
        docker rm -f $stale_compose | sed 's/^/    removed: /'
      fi
      net_list=$(docker network ls --filter dangling=true --format '  {{.Name}} ({{.Driver}})')
      if [ -z "$net_list" ]; then
        echo "  (none — nothing to remove)"
      else
        echo "$net_list"
        read -r -p "Remove these? [y/N] " dc_networks
        case "$dc_networks" in
          y|Y) docker network prune -f; did_something=1 ;;
          *) echo "  skipped: networks" ;;
        esac
      fi
      echo
      if [ "$did_something" -eq 1 ]; then
        echo "Docker disk usage after cleanup:"
        docker system df
        echo
        echo "That frees space INSIDE Docker's WSL2 allocation only."
        echo "To reclaim it on the Windows side too, from an admin"
        echo "PowerShell:"
        echo "  wsl --shutdown"
        echo "  Optimize-VHD -Path <path-to-docker-desktop-data.vhdx> -Mode Full"
        echo "(or Docker Desktop -> Settings -> Resources -> Clean / Purge data)"
      else
        echo "Nothing selected — nothing removed."
      fi
      ;;
    login)
      case "$PROJECT_ARG" in
        claude|codex) ;;
        *) echo "Usage: run.sh login <claude|codex>"; exit 1 ;;
      esac
      if [ ! -t 0 ] && [ "${LOGIN_ASSUME_TTY:-0}" != "1" ]; then
        echo "run.sh login needs a terminal: it shows a link and waits while you sign in."
        exit 1
      fi
      if [ "$PROJECT_ARG" = "claude" ]; then
        echo "Signing in to Claude Code. Open the link it prints, sign in, paste the code back here."
        compose -f sandbox.yaml run --rm sandbox claude auth login
        echo
        echo "Checking:"
        _auth_claude
        _auth_running_hermes
      else
        echo "Signing in to Codex. Open the link it prints and enter the code shown."
        echo "(Needs \"device code authorization\" enabled in your ChatGPT security settings.)"
        compose -f sandbox.yaml run --rm sandbox codex login --device-auth
        echo
        echo "Checking:"
        _auth_codex
      fi
      [ "$AUTH_FAILED" = "0" ] || exit 1
      ;;
    auth)
      echo "== Sign-in status =="
      _auth_claude
      _auth_codex
      _auth_running_hermes
      [ "$AUTH_FAILED" = "0" ] || exit 1
      ;;
    dashboard_auth)
      # Confirmed necessary any dashboard profile refuses
      # to bind (Hermes's OWN internal auth gate, independent of
      # Docker's 127.0.0.1-only port mapping) until basic_auth is
      # configured in hermes-home/config.yaml — this doesn't survive
      # a hermes-home wipe (--secrets-only or a manual rm), so it
      # needs redoing after one. Prints the config block rather than
      # editing config.yaml directly — safer than blindly patching
      # hand-maintained YAML (risk of duplicate keys / clobbering an
      # existing block).
      local da_user da_pass da_hash
      read -r -p "Dashboard username: " da_user
      read -r -s -p "Dashboard password: " da_pass; echo
      [ -n "$da_user" ] && [ -n "$da_pass" ] || { echo "Both required."; exit 1; }
      # Password goes through an env var into the container, not
      # spliced into the python source string — avoids shell/python
      # quoting issues if the password contains quotes, $, etc.
      da_hash="$(compose -f hermes.yaml run --rm -e DA_PASS="$da_pass" hermes         python -c "import os; from plugins.dashboard_auth.basic import hash_password; print(hash_password(os.environ['DA_PASS']))"         2>/dev/null | tail -1)"
      if [ -z "$da_hash" ]; then
        echo "Hash generation failed — is the hermes image built? (run.sh hermes once first)"
        exit 1
      fi
      echo
      echo "Add this to ~/.secrets/hermes-home/config.yaml (create the"
      echo "dashboard: block if none exists yet; merge by hand if one does):"
      echo
      echo "  dashboard:"
      echo "    basic_auth:"
      echo "      username: $da_user"
      echo "      password_hash: \"$da_hash\""
      echo
      echo "Then restart whichever dashboard container is running so it"
      echo "re-reads config.yaml fresh, e.g.:"
      echo "  docker restart compose-hermes_dashboard-1"
      echo "  (or _with_claude-1 / _with_codex-1 / _with_all-1 — whichever's up)"
      ;;
    models)
      # Independent of any Hermes profile — just needs the ollama
      # service itself. up -d is a no-op if it's already running.
      compose -f ollama.yaml up -d ollama >/dev/null
      docker exec compose-ollama-1 ollama list
      ;;
    update)
      do_update "$PROJECT_ARG"
      ;;
    pull)
      local model="${PROJECT_ARG:-gemma4:e2b}"
      compose -f ollama.yaml up -d ollama >/dev/null
      echo "Pulling $model ..."
      docker exec compose-ollama-1 ollama pull "$model"
      ;;
    ps)
      docker ps --format 'table {{.Names}}\t{{.Status}}\t{{.Ports}}'
      ;;
    status)
      do_status "$PROJECT_ARG"
      ;;
    health)
      bash "$INFRA/scripts/health_check.sh"
      ;;
    drift)
      [ -f "$INFRA/bootstrap/setup.sh" ] \
        || { echo "setup.sh not found at $INFRA/bootstrap/ — run drift check from wherever it lives."; exit 1; }
      bash "$INFRA/bootstrap/setup.sh" --verify
      ;;
    docker_status)
      bash "$INFRA/scripts/migrate_docker_backend.sh" --check
      ;;
    docker_migrate)
      # Gated in features.md until the current test pass is finished.
      bash "$INFRA/scripts/migrate_docker_backend.sh" --migrate
      ;;
    docker_revert)
      bash "$INFRA/scripts/migrate_docker_backend.sh" --revert
      ;;
    bootstrap)
      # Safe as a one-click task BECAUSE setup.sh is idempotent —
      # on a healthy tree this is a wall of "exists, skipping".
      [ -f "$INFRA/bootstrap/setup.sh" ] \
        || { echo "setup.sh not found at $INFRA/bootstrap/."; exit 1; }
      bash "$INFRA/bootstrap/setup.sh"
      ;;
    upgrade)
      [ -f "$INFRA/bootstrap/setup.sh" ] \
        || { echo "setup.sh not found at $INFRA/bootstrap/ — copy the new setup.sh there first."; exit 1; }
      case "$PROJECT_ARG" in
        ""|--dry-run) ;;
        *) echo "Usage: run.sh upgrade [--dry-run]"; exit 1 ;;
      esac
      # exec, not a child process: an upgrade may replace this very
      # file, and bash reads a running script from disk as it goes.
      # shellcheck disable=SC2086
      exec bash "$INFRA/bootstrap/setup.sh" --upgrade $PROJECT_ARG
      ;;
    test)
      [ -f "$INFRA/bootstrap/setup.bats" ] \
        || { echo "setup.bats not found at $INFRA/bootstrap/."; exit 1; }
      command -v bats >/dev/null 2>&1 \
        || { echo "bats not installed — sudo apt install bats (see setup.bats header)."; exit 1; }
      ( cd "$INFRA/bootstrap" && bats setup.bats )
      ;;
    check_all)
      # The full local confidence sweep, one click: does the live
      # tree look right (health), does it match what's embedded
      # (drift), does the script logic still hold (test). set -e
      # stops the chain at the first failure.
      run_target health
      run_target drift
      run_target test
      echo
      echo "== check_all: health + drift + test all passed =="
      ;;
    *)
      echo "Unknown target: $1 (see run.sh --help)"; exit 1 ;;
  esac
}

if [ -n "$TARGET" ]; then
  run_target "$TARGET"
  exit 0
fi

echo "What do you want to run? (Ctrl-C to quit)"
PS3="> "
select choice in \
  "hermes           — ephemeral chat, Ollama tier" \
  "hermes_claude    — ephemeral chat + Claude Code delegation" \
  "hermes_codex     — ephemeral chat + Codex delegation" \
  "hermes_all       — ephemeral chat + Claude Code + Codex" \
  "dashboard        — persistent dashboard, Ollama only" \
  "dashboard_claude — persistent dashboard + Claude Code" \
  "dashboard_codex  — persistent dashboard + Codex" \
  "dashboard_all    — persistent dashboard + Claude Code + Codex" \
  "dev              — dev container for a project" \
  "docs / review / sandbox" \
  "dashboard_auth   — generate a dashboard password (run from a terminal)" \
  "down             — stop the running dashboard" \
  "ollama_down      — stop the local Ollama container" \
  "models           — list pulled Ollama models" \
  "pull             — pull an Ollama model (default gemma4:e2b)" \
  "docker_clean     — free disk (prune containers/images/cache/networks)" \
  "update           — update ollama / hermes / claude, or check codex" \
  "ps / health / drift" \
  "docker backend      — status / migrate / revert (Desktop <-> native)" \
  "bootstrap / upgrade / test / check_all — setup.sh, bats suite, or all checks" \
  "hermes/dashboard with a project mounted (--project=<name>)"; do
  case "$REPLY" in
    1) run_target hermes; break ;;
    2) run_target hermes_claude; break ;;
    3) run_target hermes_codex; break ;;
    4) run_target hermes_all; break ;;
    5) run_target dashboard; break ;;
    6) run_target dashboard_claude; break ;;
    7) run_target dashboard_codex; break ;;
    8) run_target dashboard_all; break ;;
    9) run_target dev; break ;;
    10) read -r -p "which (docs/review/sandbox): " t; run_target "$t"; break ;;
    11) run_target dashboard_auth; break ;;
    12) run_target down; break ;;
    13) run_target ollama_down; break ;;
    14) run_target models; break ;;
    15) read -r -p "model to pull (blank = gemma4:e2b): " m; PROJECT_ARG="$m" run_target pull; break ;;
    16) run_target docker_clean; break ;;
    17) read -r -p "what to update (ollama/hermes/claude/codex/all): " t; PROJECT_ARG="$t" run_target update; break ;;
    18) read -r -p "which (ps/health/drift): " t; run_target "$t"; break ;;
    19) read -r -p "which (docker_status/docker_migrate/docker_revert): " t; run_target "$t"; break ;;
    20) read -r -p "which (bootstrap/upgrade/test/check_all): " t; run_target "$t"; break ;;
    21)
      read -r -p "project name (blank = none): " p
      if [ -n "$p" ]; then
        if [ ! -d "$PROJECTS_DIR/$p" ]; then
          echo "No such project dir: $PROJECTS_DIR/$p"
          echo "Available projects:"
          ls -1 "$PROJECTS_DIR" 2>/dev/null | sed 's/^/  /' || true
          break
        fi
        export HERMES_PROJECT="$p"
      fi
      read -r -p "which (hermes/hermes_claude/hermes_codex/hermes_all/dashboard/dashboard_claude/dashboard_codex/dashboard_all): " t
      run_target "$t"
      break
      ;;
    *) echo "1-21 please" ;;
  esac
done
