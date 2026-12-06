# Handoff — current state

**One page for starting a new working session. `features.md` is the
backlog and record of decisions, `roadmap.md` is the build plan; this
file says where things stand right now.**

## The goal

One central vault for all of a person's work and data (not only
code), where any AI system or AI application can connect, while each
one stays isolated from the rest of the machine and from the parts of
the vault it has not been given. Set up and managed from a browser
page, with the CLI underneath. Full statement: `features.md`, North
star. Build plan: `roadmap.md`.

## This version (v18.5)

All of roadmap Phase 1 (1.0 stays parked): the upgrade command (1.1),
the machine-readable and unattended modes (1.2), Ollama on loopback
(1.3), the disk-space warning (1.4), CI (1.5), plus the licence,
config-example and `.gitignore` cleanup, and the sign-in, one-Hermes,
Codex-companion and plain-language-delegation fixes that came out of
real use.

- **`init.sh --check --json`:** the setup report as one JSON object.
- **`init.sh --yes`:** unattended setup. Applies every offered fix
  without asking or reading stdin; exits `3` at a step only a person
  can do (sign-in, `hermes setup`, dashboard password, `wsl
  --terminate`, sudo password) with the exact instruction, and
  resumes when run again. `--json-progress` adds one JSON line per
  step.
- **`run.sh status [--json]`:** containers, Ollama and its models,
  health and drift in one summary.
- **`notes/interfaces.md`:** the schemas and the rule (fields are
  added, never renamed). Each check in `init.sh` now has a stable id.
- **`init.sh` text mode:** no longer prints "All green" while a check
  it has no fix for is still missing.

- **`setup.sh --upgrade` / `run.sh upgrade`:** brings an existing
  install's generated files up to the embedded ones. Untouched files
  are replaced (old one kept as `.bak`), files you edited are left
  alone and get a `.new` beside them, missing ones are created,
  scaffolds are never touched. `--dry-run` prints the plan and changes
  nothing. Untouched is decided by `infrastructure/.generated-manifest`
  (written by every bootstrap and upgrade) or, for installs from
  before the manifest, by the table of earlier releases' hashes inside
  `setup.sh` (`known-pristine.sh` maintains it).
- **Ollama:** port published on `127.0.0.1` unless `OLLAMA_BIND` opens
  it; `run.sh` refuses a bad value and warns on every launch while it
  is open; `health_check` reports the configured and the live binding.
- **`run.sh update claude|hermes`:** warns before a rebuild when
  Docker's disk has under 10 GB free (`UPDATE_MIN_FREE_GB`). Warns
  only; never blocks, never cleans.
- **`run.sh login <claude|codex>` and `run.sh auth`:** sign-in
  without the long `docker exec` lines. `login` runs the tool's own
  login in the sandbox image (one login covers every container, they
  share `~/.secrets`); `auth` tests Claude Code with a real one-word
  request, checks Codex has a saved login, tests Claude inside any
  running Hermes container, and names the one command that fixes each
  failure.
- **One Hermes at a time:** the chat profiles (`hermes`,
  `hermes_claude`, `hermes_codex`, `hermes_all`) refuse to start while
  a dashboard is running and say why. On Hermes v0.23.4 such a start
  fails with "Gateway connection failed; no local fallback".
  `HERMES_ALLOW_PARALLEL=1` skips the check.
- **Codex companion program:** the `hermes_codex` and `hermes_all`
  images now also install `codex-code-mode-host` (same pinned tag as
  `codex`). Without it `codex exec` answered "the workspace tool is
  unavailable". Needs an image rebuild to take effect.
- **Plain-language delegation:** setup creates
  `vault/agent_inbox/.hermes.md`, the rules Hermes reads at session
  start, so "use codex to write a joke and save it to a txt file"
  runs the right command. A scaffold: yours to edit, never replaced.
- **`scripts/check-addresses.sh`:** fails when a machine-specific IP
  address is in the repo (`address-allowlist.txt` for the few strings
  that are the same everywhere). Scans tracked files and new files
  not yet added.
- **`scripts/mask-addresses.sh`:** for the copy that gets pushed.
  Replaces every address the check reports with a placeholder, and
  any real `password_hash:` value in a YAML file. Shows the plan by
  default; `--apply` writes, only in a git repository that has a
  remote (so not in the private working copy), then runs the check.
- **`.gitattributes`:** `* text=auto eol=lf`, so scripts keep Unix
  line endings on Windows too.
- **`.github/workflows/ci.yml`:** shellcheck (errors only), the
  address check, and the three bats suites on every push.
- **Tests:** `setup.bats` 243, `init.bats` 77, `check-addresses.bats`
  10, `mask-addresses.bats` 13. In a sandbox without a Docker daemon and running as root, 16 of
  the setup tests fail for that reason only (tests 1, 40, 41, 68–71,
  77, 87, 101, 107, 119, 125, 126, 134, 138); on a real machine all
  are expected to pass.
- **Repo copies** (`scripts/run.sh`, `scripts/.vscode/tasks.json`,
  `scripts/extra/`) match what `setup.sh` embeds.

## Not yet run where it counts

The four bats suites have passed on GitHub's runner (real bats, a
real Docker daemon, a non-root user), as reported from the Actions
page. That confirms the tests; it does not exercise a real install:
no image is built there and no container runs. The rest was tested
with a stubbed Docker only. Before relying on it:
Step-by-step version with expected output and an undo:
`quick-test.md`.

1. **Upgrade on the real install.** Copy `setup.sh` and `setup.bats`
   into `<workspace>/infrastructure/bootstrap/`, then:
   `bash infrastructure/bootstrap/setup.sh --upgrade --dry-run`
   (read the plan), then the same without `--dry-run`. The first run
   has to call `setup.sh` directly because the installed `run.sh` has
   no `upgrade` target yet; afterwards `run.sh upgrade` works.
   Expect `run.sh`, `health_check.sh`, `ollama.yaml`, `tasks.json` and
   the infrastructure `.gitignore` to be replaced. Any file reported
   as EDITED was changed by hand at some point (the Dockerfiles
   patched by `fix-ddgs-uv.sh` are likely candidates): compare it
   with its `.new`.
2. **Ollama binding.** `run.sh ollama_down`, start any target,
   `run.sh health`: the "Ollama network binding" section should show
   the live binding as `127.0.0.1`. Then confirm Hermes chat still
   reaches the model and the Windows Hermes app still connects.
3. **`run.sh check_all`** for the real bats result (243 expected).
   Then `run.sh auth`: both tools should read OK, and so should any
   running Hermes container.
4. **`run.sh update claude`** once, to see the disk line with real
   numbers (it does a full rebuild, so pick a moment for it).
5. **The new modes on the real machine.**
   `bash <workspace>/init/init.sh --check --json | python3 -m json.tool`
   should print a report with `"all_ok": true` on a working install;
   `init.sh --yes` should end with "All green" and exit code 0;
   `run.sh status` should list the running containers and models.
   None of the fixes `--yes` applies (apt, DNS, Docker install) has
   been run unattended on real hardware.
6. **Codex after a rebuild.** The upgrade replaces two Dockerfiles;
   rebuild (`run.sh update claude` rebuilds every agent image), start
   `dashboard_all`, and ask Hermes in plain words to use Codex to
   write a file. The rebuild is also the first real test that the
   companion's download address is right for the pinned version: if
   it is not, the build stops at that step with a 404.
7. **CI.** The test suites pass on the runner. The first run found
   two `init.bats` tests that assumed no `bats` was installed on the
   machine; fixed. Not yet confirmed here: the `lint` and `addresses`
   jobs of the same workflow.

## Parked: external drive

**External drive for vault and models (`init.sh --data-dir`,
`run.sh data`, the `.ai-env-data` unplugged-drive guard).** Built and
tested as a separate script set (`init.sh`, `setup.sh`,
`init.bats` with 61 tests, `setup.bats` with 188, plus `setup.md`,
`quick_reference.md`, `.gitignore`). This tree's scripts do not
contain it. Parked by decision: it is not being merged for now and
nothing else waits on it (roadmap step 1.0).

## Known problems in this tree

1. **Machine addresses in the local notes.** `check-addresses.sh`
   reports six: the desktop's LAN address in `hermes_operations.md`
   (2), `local_models.md` (3) and `_archive/testing_plan.md` (1). The
   public repo has placeholders there. Left as they are in the local
   project; replace them with `<desktop-ip>` to make the check pass
   locally too.
2. **Upgrade leaves `.bak` and `.new` files** next to what it
   replaced. They are ignored by git in the infrastructure repo and
   nothing reads them; delete them once reviewed.
3. **Shellcheck in CI checks errors only.** Warnings in the existing
   scripts have not been looked at.

## Open decisions

- The six choices in `roadmap.md` section 12 (config file format,
  gateway implementation, isolation unit, default space preset, Docker
  for the Windows one-click, UI before or after model backends).
- Whether to build llama.cpp support (roadmap 5.2) ahead of order; it
  does not depend on Phases 1–4.
- Still unresolved from earlier: the Codex `codex-code-mode-host`
  failure (see the end of `features.md`), and which tools really
  support MCP (to verify per tool before relying on it).

## To verify on a real drive (when the external-drive work resumes)

Ollama on exFAT and NTFS mounts; `agent_inbox` writes as UID 1000
through a Windows-drive mount; git inside the vault on those
filesystems; model load speed through `/mnt/<letter>`; Windows
Obsidian opening a vault that lives on an NTFS drive.

## Suggested next steps, in order

1. The seven checks under "Not yet run where it counts".
2. Take the roadmap section 12 decisions; Phase 2 (vault first) and
   Phase 3 (access model) depend on them.
3. A guided first run (one command from nothing to a working chat),
   built on `init.sh --yes`, `run.sh login` and `run.sh auth`.

## Working rules

- Docs contain no dates and no machine-specific addresses.
- Claude Code and Codex use subscription logins only, never API keys.
- Secrets live in `~/.secrets`, outside the workspace and the repo.
- Every script change comes with bats tests, including the refusals.
- A release that changes an embedded file runs
  `known-pristine.sh --write <previous setup.sh>` first, so installs
  made by the previous release can still be upgraded.
- Publishing: copy the files into the public repo's folder, run
  `scripts/mask-addresses.sh` there to see the plan, then
  `scripts/mask-addresses.sh --apply`, review `git diff`, commit.
  `check-addresses.sh` must pass before a push.
- Local project name: `ai-env`. Public repo:
  `QuaziBit/local-agent-workspace`. Versioned zips:
  `vNN_ai_env_proj.zip`.
