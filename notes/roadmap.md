# Roadmap

**The build plan for the North star in `features.md`: one central
vault for all of a person's work and data, where any AI system or AI
application can connect, while each one stays isolated from the rest
of the machine and from the parts of the vault it has not been given.
Set up and managed from a browser page, with the CLI underneath.**

`features.md` keeps the backlog, the decisions and the history. This
file is the order of work: what gets built, in which phase, what each
step touches, how it is tested, and what "done" means. Sizes are
S / M / L (a sitting, a few sittings, a stretch of work), never dates.

---

## 0. Where we are now

What already exists and the plan builds on (checked against the code,
not from memory):

| Area | What exists | Where |
|---|---|---|
| Install | `init.sh` checks the machine, asks where the workspace lives (`--dir`), offers fixes, then runs `setup.sh`; copies itself into `<root>/init/` | `scripts/init.sh` |
| Vault on another drive (**built and tested, parked, not in this tree**) | `--data-dir` moves `vault/` and `models/`; `.ai-env-data` marker; containers refuse to start while the drive is missing; `run.sh data` | a separate script set; parked (Phase 1, step 1.0) |
| Vault layout | Spaces already exist as folders: `agent_inbox`, `programming`, `security`, `research`, `ideas`, `projects`, `archive`, `personal` | `setup.sh` |
| Isolation (today's form) | Every agent container mounts each vault folder separately: read-only, except `agent_inbox`. `personal/` is never mounted (ADR 0010). `sandbox` mounts no vault at all. `docs` and `review` have no network | 11 compose files embedded in `setup.sh` |
| History | The vault and `agent_inbox` are each a git repository | `setup.sh`, checked by `health_check` |
| Tools | Claude Code, Codex, Hermes (+ Ollama), in chat and dashboard profiles, with `--project=` mounts | compose files, `run.sh` |
| Operations | `run.sh` menu and targets: `health`, `drift`, `status`, `update`, `upgrade`, `login`, `auth`, `models`, `pull`, `docker_clean`, `check_all`, Docker backend migration | embedded `run.sh` |
| One choke point | Every container start goes through `compose()` in `run.sh` | embedded `run.sh` |
| Tests | `init.bats` (77), `setup.bats` (243), `check-addresses.bats` (10); Docker and `curl` stubbed on PATH for behaviour tests | `scripts/*.bats` |

What this means for the plan: the access model is not new machinery.
It is today's hand-written mount lists made configurable. Spaces exist,
read-only mounts exist, "never mount personal" exists. What is missing
is a way for the user to choose, a check that the choice really holds,
and a way to connect tools that do not run in our containers.

Two things found while checking, fixed early (Phase 1):
- `ollama.yaml` published `"11434:11434"`, which listens on every
  interface, so anyone on the same network could use the local Ollama.
  Fixed in step 1.3: loopback by default, like the dashboards.
- Existing installs never received changes to embedded files
  (`create_file_if_missing` skips existing ones). Fixed in step 1.1:
  `setup.sh --upgrade`.

---

## 1. What "done" looks like

The North star is met when a person who has never seen this project
can do this without reading any docs:

1. **Windows:** download one zip, double-click `bootstrap`. **Linux:**
   run one command. A browser page opens.
2. Choose where the vault lives (this machine, or an external drive).
3. Pick a starting set of spaces (for example *work, personal,
   finance, research, writing, projects*), and mark which ones are
   **local-only** (never sent to a cloud AI).
4. Tick the AI tools to connect (Claude Code, Codex, Hermes with a
   local model, AnythingLLM, LM Studio, …) and, in one table, what
   each tool may see: *none*, *read*, or *read + inbox*.
5. Press **Test**. For every tool, the page shows real results from
   inside that tool's isolation: it could read the spaces it was
   given, could not read the others, and could write only to the
   inbox.
6. From then on, the same page shows the vault, the tools, what each
   one can see, what they wrote, and buttons to start, stop, update
   and change grants.

Everything the page does, the CLI can do on its own (SSH, headless
boxes, scripts).

---

## 2. Principles (decided, apply to every phase)

- **The CLI is the engine.** UI, Windows bootstrap and portable
  installer only call `init.sh`, `setup.sh` and `run.sh`. No setup
  logic lives anywhere else.
- **Default deny.** A new tool sees nothing; a new space is visible to
  nobody. Everything visible was granted on purpose.
- **Verify, never trust.** Every claim the system makes about
  isolation is checked from inside the tool's own container or
  gateway session, never taken from the tool's own report or from the
  config file.
- **Nothing changes for an existing install unless the user asks.**
  The first version of every new mechanism reproduces today's
  behaviour exactly, and a test proves it.
- **Plain files.** Config is short line-based text files that bash can
  read with `read`, Python can read with `split()`, and a person can
  edit by hand. No YAML or JSON parser is needed in bash.
- **Honest limits are stated in the UI**, not only in docs (section 11).
- **Docs:** no dates, no machine-specific addresses.

---

## 3. Phase overview

| Phase | Goal | Size | Needs |
|---|---|---|---|
| 1. Foundations | Upgrade path, JSON/`--yes` interfaces, the Ollama port, CI | M | — |
| 2. Vault first | A general-purpose vault in one step, without Docker | M | 1 |
| 3. Access model | Spaces, grants, local-only labels, enforced through mounts and verified by canaries | L | 1, 2 |
| 4. Connect any tool | `connect <tool>`, a vault gateway (MCP) for tools outside our containers, a read/write log | L | 3 |
| 5. Local model backends | llama.cpp, LM Studio, AnythingLLM and others; unrestricted models on local-only data | M | 3 (4 for apps) |
| 6. Browser UI | Dashboard first, then actions, then the first-run wizard | L | 1–4 |
| 7. Windows one-click | `bootstrap.ps1` from a bare Windows machine to the wizard | M | 1, 6 |
| 8. Portable drive | The whole stack on an external SSD, Windows and Linux | L | 1, 7 |
| 9. Release | Releases, CI badges, a short demo, contribution guide | S | any |

Phases 5 and 6 can run side by side once Phase 4 has its interfaces.
Milestones a user would notice: **after 2** "I have a vault",
**after 3** "my tools only see what I allow", **after 4** "any app can
connect", **after 6** "I never touch a terminal", **after 7** "my
Windows friends can install it", **after 8** "it lives on my drive".

---

## Phase 1 — Foundations

Nothing here is visible to a user, but every later phase depends on it.

### 1.0 Merge the external-drive scripts — S (parked)

The `--data-dir` work (`init.sh`, `setup.sh`, `init.bats`,
`setup.bats`, plus `setup.md`, `quick_reference.md` and `.gitignore`)
was built and tested as a separate script set and is not in this
tree. Parked by decision; the rest of Phase 1 goes ahead without it.
When it is picked up: merge it, run both suites, regenerate the live
`run.sh` and `health_check.sh`, and try it on a real drive.

Until then, everything below that mentions `--data-dir`, `data_dir`,
`run.sh data`, the data-drive preflight or the `.ai-env-data` marker
(in 1.2, 2.2, 5.2, 6.4, Phase 8 and section 11) describes the state
after that merge, and is built without those parts in the meantime.

### 1.1 Upgrade path for existing installs — M (built)

Problem: files generated by `setup.sh` are only written when missing,
so fixes never reach existing installs, and today the user has to
delete live files and re-run.

Build:
- When `setup.sh` writes a generated file, it records the file's
  sha256 in `infrastructure/.generated-manifest`
  (`<sha256>  <relative path>`).
- New `setup.sh --upgrade` (and `run.sh upgrade`). For each embedded
  file:
  - live file matches the manifest (user never edited it) and the
    embedded content differs → back it up to `<file>.bak`, replace,
    update the manifest;
  - live file was edited by the user → write `<file>.new` next to it,
    leave the live file alone, list it in the report;
  - missing → create (today's behaviour).
- Installs that have no manifest yet: compare against the embedded
  content of the previous release (kept as hashes in `setup.sh`), so
  untouched files from older versions are recognised as unedited.
- `--upgrade --dry-run` prints the plan and changes nothing.

Touches: `setup.sh`, the embedded `run.sh`, `setup.bats`.
Tests: untouched file replaced with `.bak`; edited file gets `.new`
and is left unchanged; dry run changes nothing (checked by hashing the
tree before and after); missing file created; manifest updated.
Done when: an install made by an older version gets the new `run.sh`
and `health_check.sh` with one command, and a hand-edited compose
file is never overwritten.

As built:
- Manifest paths are relative to the workspace root, so a renamed or
  relocated root keeps working. Scaffolds are never listed and never
  replaced.
- The "previous release" hashes live in a table inside `setup.sh`,
  maintained by `scripts/known-pristine.sh` (it bootstraps the old
  and the new `setup.sh` into throwaway folders and records every
  generated file whose content changed). The table currently covers
  the two releases before this one.
- A plain re-run of `setup.sh` records an existing file in the
  manifest only when it is identical to the embedded one, so an
  edited file can never be mistaken for an untouched one.
- Upgrade writes generated files only: no Docker calls, nothing under
  `~/.secrets`, no vault content, no vault commit. It makes one commit
  in the infrastructure repo; `.bak` and `.new` are git-ignored there.
- `run.sh upgrade` hands over with `exec`, because the upgrade may
  replace `run.sh` itself while it runs.
- The summary says when compose files changed (containers must be
  stopped and started) and when Dockerfiles changed (rebuild).
- Tests: 22 in `setup.bats`, including each refusal and a dry run
  checked by hashing the whole tree before and after; each guard was
  mutation-checked. Not yet run against a real install.

### 1.2 Machine-readable interfaces — M (built)

Everything the UI and the Windows bootstrap need, as stable JSON:
- `init.sh --check --json`: one object per check
  (`id`, `state: ok|missing|warn|error`, `message`, `fix`), plus
  `workspace_root`, `data_dir`, `schema: 1`.
- `init.sh --yes`: takes every default and every offered fix without
  asking; combined with `--dir` and `--data-dir`, a full unattended
  install. Steps that need a person (logins, reboot, a new shell for
  the docker group) are reported as `state: needs_user` with the exact
  instruction, and the run exits with a distinct code (for example
  `3`) so a front end can show the step and then resume.
- `init.sh --yes --json-progress`: one JSON line per step while it
  runs (`step`, `state`, `message`), for the UI's and bootstrap's
  progress bars.
- `run.sh status --json`: containers and their profiles, Ollama
  reachable and its models, the data drive, health and drift results,
  update availability.
- `notes/interfaces.md`: the schemas, with the rule that fields are
  only added, never renamed, and that `schema` goes up when anything
  breaks.

Touches: `init.sh`, embedded `run.sh`, both bats files, new
`notes/interfaces.md`.
Tests: output parses as JSON (`python3 -m json.tool`) in every state
(fresh machine, healthy install, missing drive); exit codes; `--yes`
never reads stdin (run with `</dev/null`).

As built (`notes/interfaces.md` is the reference):
- Each check carries a stable id; the JSON has `fix`, `action` and
  `notes` per check, `all_ok`, and `next`. `error` exists as a state
  name but nothing emits it yet.
- No `data_dir` field and no data-drive part in `status`: both belong
  to the parked external-drive work and can be added later without
  breaking the schema.
- `--yes` exits `0` done, `1` error, `3` needs a person. A fix that
  is applied and whose check still fails is an error, not a loop. A
  missing check with no fix stops the run even when a later one is
  fixable. The git identity runs unattended only with `INIT_GIT_NAME`
  and `INIT_GIT_EMAIL`; a sudo password is a step for a person.
- `run.sh status --json` has no update-availability field: finding
  out pulls from the network.
- Known limit: Docker Desktop's WSL integration makes `--yes` stop
  every time (`docker.backend` is missing with no scriptable fix).
- Tests: 25 in `init.bats`, 9 in `setup.bats`, each guard
  mutation-checked. The fixes themselves (apt, DNS, Docker install)
  have never run unattended on real hardware.

### 1.3 Ollama on loopback by default — S (built)

- `ollama.yaml`: `"${OLLAMA_BIND:-127.0.0.1}:11434:11434"`. Containers
  reach Ollama by service name inside the compose network, and the
  Windows Hermes app reaches the stack through the Hermes Remote
  gateway, so nothing current should break (still to confirm on the
  real machine).
- `OLLAMA_BIND` is read from `workspace.env` or the shell (the shell
  wins, as in compose). Setup does not write the line: the default
  lives in `ollama.yaml`, so `workspace.env` stays identical to the
  file every install already has. A machine that serves its container
  Ollama to the LAN on purpose adds `OLLAMA_BIND="0.0.0.0"`.
- `run.sh` checks the value in `compose()`, for every launch that
  includes `ollama.yaml`: anything that is not an IPv4 address is
  refused before a container starts; any address outside `127.*`
  prints a warning, once per invocation.
- `health_check`: the compose file has the loopback form; the
  configured binding; and, when the container is running, whether its
  real published address matches (a published port is fixed at
  container creation, so an old container keeps the old binding until
  it is removed and started again).
- Reaches existing installs through the 1.1 upgrade (`handoff.md`).
Tests: 11 added to `setup.bats`, covering the generated form, a scan
that no compose file publishes beyond loopback, the override and its
precedence, the refusals, the warning, and the three health results.
Each guard was mutation-checked (broken on purpose, tests failed).

### 1.4 Disk-space check before `update` — S (built)

`run.sh update claude` and `update hermes` (the two that rebuild
images) print the free space where Docker keeps its data and warn
below 10 GB (`UPDATE_MIN_FREE_GB`), pointing at `docker_clean`. It
warns only: it never blocks and never cleans. When Docker's data
folder is not visible from the distro (the Docker Desktop backend),
it says the check was skipped instead of guessing. 5 tests.

### 1.5 CI on GitHub — S (built)

- GitHub Actions: `shellcheck` on every script, `init.bats` and
  `setup.bats` on `ubuntu-latest`. The runner has Docker and a normal
  user, so several of the 16 tests that fail in a root sandbox without
  Docker should pass there; the ones that still need a real machine
  are tagged and skipped with a reason.
- A grep step that fails the build if an IPv4 address other than
  loopback, `0.0.0.0` or the documentation ranges appears in tracked
  files (the check done by
  hand before commits, made automatic).
Done when: every push shows a green or red check, and the README has
the badge.

As built: `.github/workflows/ci.yml` with three jobs (shellcheck at
error severity plus `bash -n`; `scripts/check-addresses.sh`; the three
bats suites). The address check also allows entries in
`scripts/address-allowlist.txt`, for strings that are the same on
every machine, and `mask-addresses.sh` does the replacing in the copy
that is pushed. The bats suites pass on the runner with no skip tags
needed. Not yet confirmed: the shellcheck job.

---

## Phase 2 — Vault first

Make "a vault" the first thing a user gets, useful for any kind of
work, with no Docker required.

### 2.1 Spaces as data, not code — M

Today the space names are in a `mkdir` line in `setup.sh` and in 11
compose files. Make them data:
- `vault/.ai-env/spaces`, one space per line:
  `<name> <label>` where label is `local-only` or `cloud-ok`.
  Lines starting with `#` are comments.
- Reserved, always present: `agent_inbox` (where tools write) and
  `.ai-env` (config, never mounted into any tool).
- **Presets** at install time (`--preset`):
  - `general`: work, personal, finance, research, writing, projects,
    archive (personal and finance default to `local-only`);
  - `developer`: today's set: programming, security, research,
    ideas, projects, archive, personal (personal `local-only`);
  - `empty`: only the reserved ones.
  Existing installs are migrated to a `spaces` file describing exactly
  the folders they already have, so nothing moves.
- `run.sh space list | add <name> [--local-only] | label <name>
  <label> | rename <old> <new>`. Never `remove`: deleting a space is
  done by the user in their file manager; the command only stops
  using it (and says so).
- Name rules match the folder rules already in `init.sh`
  (`[A-Za-z0-9._-]`, no spaces), so a space name is always safe in a
  compose file.

Touches: `setup.sh` (layout + migration), embedded `run.sh`, the
vault `README` template, `setup.bats`.
Tests: each preset creates the right folders and file; migration of a
`developer`-layout vault produces the same folder list; invalid names
refused; `.ai-env` never appears in any generated mount (checked again
in Phase 3).

### 2.2 `init.sh --vault-only` — M

For people who only want the vault, or want to start there:
- Needs only `bash` and `git`. No Docker, no WSL checks beyond the
  basics. Linux and WSL first; macOS later, because the scripts use
  GNU tools (`realpath -m`, `findmnt`, `stat -c`).
- Creates the vault (in the workspace or with `--data-dir`), the
  spaces from the preset, git with a first commit, the vault
  `README.md` and `AGENTS.md` (the rules every tool reads: what the
  spaces are, write only to `agent_inbox`, how to name files there),
  and an Obsidian-friendly layout (`_templates/`, `.obsidian/` left to
  Obsidian).
- Writes a small `run.sh` whose container targets say "the agent stack
  is not installed: `init.sh` without `--vault-only` adds it", so the
  next step is obvious.
- Running plain `init.sh` later on the same folder adds the stack
  around the existing vault, keeping it as is.

Tests: on a stubbed machine without `docker`, `--vault-only --yes`
succeeds and creates a committed vault; running the full `init.sh`
afterwards keeps every vault file byte for byte.

### 2.3 Conventions for any kind of work — S

- Decide the session-capture convention (open in `features.md`) in a
  general form: every tool writes to
  `agent_inbox/<tool>/<topic>/<name>.md` with a small front matter
  block (`tool`, `space` it drew from, `summary`). The user reviews and
  moves accepted notes into a space; the inbox is a queue, not a home.
- Rewrite README and `setup.md` wording from "repo/code" to
  "work/data" wherever a feature is not about code.
- Note templates for non-code work (meeting, research note, decision,
  document summary) in `_templates/`.

---

## Phase 3 — Access model

The core of "isolated from the system and from some data". Built on
the container stack, where real enforcement is possible.

### 3.1 Tools and grants files — M

- `infrastructure/access/tools`, one line per tool:
  `<tool> <class> <profiles>`, for example
  `claude-code cloud dev,docs,review`
  `codex cloud dev,docs,review`
  `hermes-local local hermes,dashboard`
  `hermes-claude cloud hermes_claude,dashboard_claude`
  Class is `local` (nothing leaves the machine) or `cloud`.
- **Hermes class is read from its config, not assumed:** if
  `model.base_url` points at the `ollama` service, loopback or a
  private-range address, it is `local`; anything else is `cloud`.
  A profile that delegates to Claude Code or Codex is always `cloud`.
- `infrastructure/access/grants`, one line per grant:
  `<tool> <space> <level>` with level `none`, `read` or `inbox`
  (`inbox` = read the space, write to `agent_inbox`). Anything not
  listed is `none`.
- Both live in `infrastructure/`, outside the vault, and are never
  mounted into a tool, so a tool cannot grant itself access.
- Migration writes grants that reproduce today's mounts exactly: every
  agent profile `read` on programming, security, research, ideas,
  projects, archive and write on `agent_inbox`; `personal` `none`;
  `sandbox` nothing.

### 3.2 Generated mounts — L

- Remove the vault mount lines from the 11 compose files (via the
  upgrade path). Each tool's base compose file keeps only its own
  non-vault mounts.
- In `compose()` (the single choke point):
  work out which tool the profile belongs to, read its grants, and
  write `compose/.generated/<profile>.vault.yaml` with one bind mount
  per granted space: `:ro` for `read`, `agent_inbox` read-write for
  `inbox`. Pass it as an extra `-f`. Compose merges `volumes:` from
  several files by container path, so the result is the same service
  with exactly the granted mounts.
- `--project=` mounts stay as they are (a project is a grant of its
  own, shown in the access table as `project:<name> rw`).
- `run.sh access show <profile>` prints the mounts a launch would get,
  without starting anything.

Tests (the most important ones in the plan):
- With migrated default grants, the generated mounts for every profile
  equal today's hand-written list. This is the "nothing changes" proof.
- A space with `none` never appears in any generated file; `.ai-env`
  and `personal` (under defaults) never appear.
- `read` is always `:ro`; only `agent_inbox` is ever writable.
- Mutation check: break the generator (drop `:ro`) and the tests fail.

### 3.3 Local-only enforcement — S

- The generator refuses to start a `cloud` tool that has any grant on
  a `local-only` space: exit 1, message names the tool, the space and
  the fix (`run.sh grant <tool> <space> none` or relabel).
- `run.sh grant` refuses to create such a grant in the first place,
  and says why ("whatever a cloud AI reads is sent to its provider").
- Labelling an already granted space `local-only` lists the cloud
  tools that would lose access and asks first (`--yes` to skip).

### 3.4 Least-privilege credentials — S

The Hermes profiles already mount only the login they delegate to.
The general agent containers (`dev`, `docs`, `review`, `sandbox`)
mount both the Claude and the Codex credential folders, because both
CLIs live in that image. Add `--tool=claude|codex` to those targets
(default: both, as today) and mount only the chosen login, so a
session meant for Codex has no way to read the Claude login, and the
reverse. The access table then treats them as two tools.

### 3.5 Canary verification: `run.sh access test` — M

The "verify, never trust" step for containers:
- Every space gets a hidden `.ai-env-canary` file with a random token
  (regenerated on each test, git-ignored).
- `run.sh access test <tool|all>` starts each profile with its real
  generated mounts and runs a fixed probe inside the container: try to
  read every space's canary, try to write to every space, write and
  delete a file in `agent_inbox`, try to read `~/.secrets` paths that
  should not be there.
- The report compares what happened against the grants:
  `expected read, could read` ✓; `expected none, could read` ✗ (a
  real failure, exit 1).
- `--json` for the UI.

Tests: with stubs, the comparison logic; on a real machine (in the
real-hardware checklist), the full run.

### 3.6 Write history per tool — S

- When a `run --rm` profile exits, `run.sh` commits any change in
  `agent_inbox` (its own git repo) with the message
  `<tool>: <n> file(s)`. Dashboards commit on `down` and on a timer
  while running.
- `run.sh inbox` lists recent writes by tool, from that history.
- Reads cannot be logged through plain mounts; the gateway (4.2) can.
  The UI says which tools are "reads logged" and which are not.

### 3.7 CLI surface — S

`run.sh access` (table: tools × spaces, with labels), `grant`,
`revoke`, `access show`, `access test`, `space …`. Every command has
`--json`. The menu gets an "Access" section.

**Phase 3 done when:** a user can say "Codex may read *work* and
*research*, nothing else; Hermes with the local model may also read
*finance*", the test proves it from inside each container, and an
attempt to give Codex *finance* (local-only) is refused with a clear
reason.

---

## Phase 4 — Connect any tool

Our own containers cover Claude Code, Codex and Hermes. Everything
else (desktop apps, local LLM front ends, the next agent) needs a way
in that keeps the same grants.

### 4.1 Connector registry and `run.sh connect` — M

- `infrastructure/connectors/<tool>.sh`, one small file per tool, each
  defining the same functions: `detect` (is it installed or reachable),
  `class` (local/cloud), `connect` (write that tool's own config so it
  reaches the vault the right way), `disconnect`, `test`.
- Three ways a connector can work, in order of preference:
  1. **Container profile** (ours): real filesystem isolation. Claude
     Code, Codex, Hermes, llama.cpp.
  2. **Gateway (MCP or HTTP)**: the tool gets no folder at all, only
     the gateway, which enforces grants and logs reads. For apps that
     run outside our containers.
  3. **Plain folder**: the tool is pointed at an exported folder.
     Weakest; shown in the UI as "not isolated", only offered when the
     tool supports nothing else.
- `run.sh connect <tool>`, `run.sh disconnect <tool>`,
  `run.sh tools` (connected tools, how, class, last test result).
- Connecting a tool adds it to `access/tools` with no grants (default
  deny); the UI then shows it in the grant table.
- **Every connector is verified against the real tool before it
  ships.** Which apps support MCP, which transport, and where they keep
  their config changes between versions; the connector file records the
  version it was tested with.

### 4.2 Vault gateway — L

A small server that is the only way gateway-connected tools see the
vault.
- Runs as its own compose profile (`gateway`), with the vault mounted
  read-only plus `agent_inbox` read-write, bound to `127.0.0.1` only
  (port to pick, for example 9121; 9119 is Hermes, 9120 is the UI).
  Can also run as a plain Python process for `--vault-only` installs.
- Speaks MCP (the standard most AI apps are adopting) with a small,
  fixed set of operations: `list_spaces`, `list`, `read`, `search`,
  `write_inbox`. No delete, no move, no write outside the inbox, no
  shell.
- **One token per tool**, kept in `~/.secrets/gateway/<tool>.token`.
  The token identifies the caller; the gateway applies that tool's
  grants and labels, exactly as the mount generator does (same files,
  same rules, a shared function).
- **Read log:** every call appended as one JSON line to
  `infrastructure/logs/gateway.jsonl` (time, tool, operation, path,
  allowed or refused). Outside the vault, so a tool can never read or
  edit the log.
- Paths are resolved and checked after resolving symlinks, so a link
  inside a space cannot point out of it.
- Test with a fake client: wrong token refused; reading a `none` space
  refused and logged; `..` and symlink escapes refused; a cloud tool
  denied a local-only space; `write_inbox` lands under
  `agent_inbox/<tool>/`.
- Decision to take when starting (see section 12): the official MCP
  Python SDK in the gateway's own container (recommended: protocol
  details are someone else's problem), or a stdlib-only server
  (matches the UI's zero-dependency rule, more to maintain).

### 4.3 Gateway mode for our own containers — S

Optional per tool: instead of mounts, a container gets no vault mounts
and reaches only the gateway on an internal network. That gives our
own tools a read log too, at the cost of the tool working through MCP
instead of files. Offered per tool; mounts stay the default.

### 4.4 First connectors, in order — M

1. Claude Code, Codex, Hermes: wrap what exists (container profiles).
2. Hermes desktop app (Windows): the Remote gateway connection that
   already works (`http://127.0.0.1:9119`), written down as a
   connector with a test.
3. MCP-capable desktop apps, each verified first: Claude Desktop,
   AnythingLLM, LM Studio, and Open WebUI.
4. Anything else: plain folder export, marked not isolated.

**Phase 4 done when:** a desktop app that was never in our containers
can be connected in one command, can only read what its grants allow,
every read shows up in the log, and the refusals show up too.

---

## Phase 5 — Local model backends

More ways to run local models, including unrestricted ones, as
first-class `local` tools. This joins the access model naturally: a
local model is the one kind of tool allowed to read local-only spaces,
because nothing leaves the machine.

### 5.1 Backend list and `run.sh backend` — M
- `infrastructure/access/backends`: `<name> <base_url> <kind>`
  (ollama, llama.cpp, lmstudio, other OpenAI-compatible).
- `run.sh backend use <name>` writes the URL into both places Hermes
  needs it (`model.base_url` and `custom_providers[0].base_url`),
  backing up `config.yaml` first, and checks `/v1/models`.
- Class follows the URL (3.1), so pointing Hermes at a remote API flips
  it to `cloud` and local-only grants are refused at the next start.

### 5.2 llama.cpp profile — M

Why: `llama-server` loads any GGUF file directly, supports new model
architectures before Ollama does, and gives full control of
quantization, context size and the GPU/CPU split. It is the most
direct way to run unrestricted fine-tunes from Hugging Face. It is
`local` class, so it may be granted local-only spaces.

Independent of Phases 1–4: it can be built ahead of order. A new
compose file reaches an existing install by re-running `setup.sh`
(missing files are created); the new `run.sh` targets need the 1.1
upgrade path, or the live `run.sh` regenerated by hand until then.

Build:
- **`compose/llamacpp.yaml`**, service `llamacpp`:
  - image from upstream: `ghcr.io/ggml-org/llama.cpp:server-cuda`
    (NVIDIA, same GPU passthrough block as `ollama.yaml`) or `:server`
    (CPU only), chosen by `LLAMACPP_IMAGE` in `workspace.env`; pinned
    to a build-numbered tag, never a moving tag, so an update is a
    deliberate `run.sh update llamacpp`;
  - models: `${MODELS_DIR}/gguf:/models:ro`, so it follows
    `--data-dir` to an external drive and the existing data-drive
    preflight protects it like Ollama;
  - **router mode**: `--models-dir /models --models-max 1`. Every
    `.gguf` in `models/gguf/` can be selected by name in the request's
    `model` field without a restart; `--models-max 1` keeps one model
    in VRAM at a time;
  - `--jinja` passed explicitly (tool calling needs the model's chat
    template; recent builds may enable it by default, passing it is
    harmless either way), `-c 65536` (Hermes refuses below 64K, see
    `local_models.md`), `-ngl 99` (all layers on GPU; lower it for
    models bigger than VRAM), `--host 0.0.0.0 --port 8080` inside the
    container;
  - published as `127.0.0.1:8080:8080` only, like the dashboards.
- **`run.sh` targets**: `llamacpp_up`, `llamacpp_down`,
  `llamacpp_models` (lists `/v1/models`), `gguf_pull <hf-repo>
  <file.gguf>` (downloads into `models/gguf/` from Hugging Face in a
  throwaway container, checks free space first, refuses to overwrite),
  and `update llamacpp`. Menu and `tasks.json` entries to match.
- **Hermes connection**: base URL `http://llamacpp:8080/v1` in both
  `config.yaml` places. Until `run.sh backend use` (5.1) exists, a
  documented `hermes setup` walkthrough (Custom endpoint, Chat
  Completions) like the Ollama one in `local_models.md`; the Hermes
  profiles get `-f llamacpp.yaml` the same way they get `ollama.yaml`.
- **One GPU, two engines**: Ollama and llama.cpp compete for VRAM.
  `llamacpp_up` warns when the Ollama container is running (and the
  reverse) and offers to stop it; it never stops it silently.
- **No shared model files with Ollama.** Ollama stores GGUF data as
  hash-named blobs; linking into them breaks on Ollama updates. Two
  folders, and `run.sh data` shows the size of each.
- `health_check`: when `llamacpp` is running, `/health` answers and
  `/v1/models` lists at least one model.

Tests: generated compose has the loopback port, the `:ro` models mount
and a pinned tag; `llamacpp_up` refuses while the data drive is
missing; the Ollama-running warning; `gguf_pull` refuses an existing
file and bad names (stubbed `docker`/`curl`). Real machine: a model
loads on the GPU, Hermes completes a chat **and a tool call** through
it (the 5.4 test), and a 64K context fits.

To verify when building (upstream moves fast): the exact current
router-mode flags and model-selection behaviour, whether `--jinja` is
now the default, and the GPU image's CUDA version against the
installed driver.

### 5.3 External engines — S
LM Studio (Windows side, default port 1234) and any other
OpenAI-compatible server as external backends. Reaching a Windows
service from WSL depends on WSL's networking mode; the connector's
`test` checks it and says which mode is needed.

### 5.4 Model list with a tool-calling test — M
- `infrastructure/access/models`: friendly name → source (Ollama tag,
  Hugging Face repo, local file), backend, and a `tools` flag.
- `run.sh model test <name>`: a real chat round trip **and** a real
  tool call. Tool calling is the compatibility test, because Hermes
  delegation needs it and many uncensored fine-tunes are weak at it.
  The result is stored next to the model and shown in the UI.

### 5.5 Front-end apps as optional profiles — M
AnythingLLM and Open WebUI as compose profiles: loopback port, the
vault through the gateway (4.2) or read-only mounts generated from
their grants, never the whole vault. Decide together with the
vector-database item under Possible in `features.md`, since both
bring document search.

---

## Phase 6 — Browser UI

The front door. Built in three releases so it is useful early.

### 6.1 Launcher and security shell — M
- `ui.py`: Python standard library only (`http.server`, `json`,
  `subprocess`, `secrets`). Started with `run.sh ui`, or directly from
  `init/` before anything is installed. Opens the browser itself.
- Binds `127.0.0.1:9120`. A random token per launch, passed in the
  URL it opens and required on every request. Host header must be
  `127.0.0.1:9120` or `localhost:9120` (stops DNS rebinding). Origin
  checked on every state-changing request; no CORS headers at all.
- Actions are a fixed list mapped to fixed CLI argument arrays, never
  a command string and never a shell. Arguments from the page (a tool
  name, a space name) are checked against the same name rules as the
  CLI before use.
- Never reads or returns anything from `~/.secrets`; never mounts or
  touches the Docker socket itself, only calls `run.sh`.
- One static HTML page, plain JS, no build step, polling JSON.
- Tests (curl against a running launcher, in bats): no token → 403;
  wrong Host → 403; foreign Origin on POST → 403; unknown action → 400;
  a name with `../` → 400; nothing listens on a non-loopback address.

### 6.2 Dashboard, read-only — M
From `run.sh status --json`, `access --json`, `tools --json`,
`inbox --json`:
- the vault: where it lives, the drive present or not, size, last
  commit;
- spaces with their labels;
- the access table (tools × spaces), with "reads logged" or "not
  logged" per tool;
- recent inbox writes by tool, and recent gateway refusals;
- containers running, Ollama and other backends with their models,
  health and drift, updates available.

### 6.3 Actions — M
Grant and revoke from the table (with the local-only refusal shown
inline), connect and test a tool, start and stop profiles, `update`,
`pull` a model, relabel a space, `upgrade`. Each one is a CLI call;
the page shows its output. Anything that removes access or stops a
running tool asks first.

### 6.4 First-run wizard — L
For a machine with nothing installed yet; the launcher ships in the
scripts folder and runs before setup:
1. Machine check (`init.sh --check --json`), with each gap and its fix.
2. Where the vault lives: default, or an external drive (the
   `--data-dir` checks, with Windows `D:\` spellings accepted).
3. Preset and spaces, with local-only ticks.
4. Install: `init.sh --yes --json-progress`, streamed. `needs_user`
   steps (Claude and Codex logins, `hermes setup`, the dashboard
   password, a new shell for the docker group) are shown with the
   exact command and a "done, continue" button; the page never fakes
   them.
5. Tools to connect, then the grant table.
6. Test (3.5 and the gateway test), with every result visible.

**Phase 6 done when:** the "What done looks like" list in section 1
works end to end on Linux, without a terminal after the first
command.

---

## Phase 7 — Windows one-click

`bootstrap.ps1`, a thin script whose only job is getting a bare
Windows machine to the wizard:
1. Check virtualization and WSL; `wsl --install -d Ubuntu` if missing.
2. Reboot if Windows needs one, and resume after it (a RunOnce entry
   that re-launches the script), saying so before rebooting.
3. Enable systemd in the distro; install native docker-ce inside WSL
   (the path `migrate_docker_backend.sh` already supports). Docker
   Desktop stays supported but is not what the one-click installs (no
   separate app, no licence question, and it is the only form that can
   travel in Phase 8).
4. Copy the scripts into the distro and run the wizard's launcher;
   open the Windows browser at the URL with its token.
5. Shipped as `bootstrap.cmd` (double-clickable; it calls PowerShell
   with `-ExecutionPolicy Bypass` for that one script only) plus
   `bootstrap.ps1`.
Tests: PowerShell script analysis in CI, and a real run on a clean
Windows VM in the real-hardware checklist.

---

## Phase 8 — Portable drive

As designed in `features.md` (Roadmap step 5), now with the pieces it
needs:
- **Windows:** `install.ps1` (rootfs, `wsl --import` onto the drive,
  the wizard inside), `attach.ps1` (`wsl --import-in-place` on any PC,
  start), `detach.ps1` (stop containers, `wsl --terminate`, safe to
  eject). NTFS, USB 3 SSD, size cap with `wsl --manage --resize`.
- **Linux:** (A) workspace and vault on an ext4 drive, root derived
  from the scripts' own location so a different mount point per
  machine just works; (B) offline: `docker save` images onto the
  drive, `docker load` on a new host.
- Credentials travel inside the distro, so the drive must be encrypted
  (BitLocker To Go, LUKS); the installer checks and warns loudly.
- Depends on 1.1 (upgrade), 1.2 (`--yes`), 7 (bootstrap pieces).

---

## Phase 9 — Release and reach

- GitHub Releases: one zip per version with the scripts and
  `bootstrap.cmd`; a `CHANGELOG.md` by version.
- README: one paragraph on who it is for (anyone who wants their notes,
  documents and projects in one place, used by several AI tools, each
  seeing only what they should), a screenshot of the access table, a
  short screen recording of the wizard.
- `CONTRIBUTING.md` with the rules that matter: bats tests for every
  change, no dates in docs, no machine addresses, connectors verified
  against the real tool.

---

## 10. Testing strategy (all phases)

- **Unit and behaviour (bats):** stubs for `docker`, `curl`, `wslpath`
  on PATH, as today. Every new command gets tests for its refusals as
  well as its success path, and the security-relevant ones get a
  mutation check (break the guard, confirm a test fails).
- **"Nothing changes" proofs:** generated mounts under migrated grants
  equal today's lists; an upgrade of an untouched install yields
  today's files.
- **Inside-the-box checks:** canaries (3.5) and the gateway test
  client (4.2) are part of the product, not only of the test suite,
  so a user can run them any time.
- **CI** (1.5) runs everything that does not need real hardware.
- **Real-hardware checklist** (`notes/real-hardware-checks.md`), run
  before a release and when a phase touches it: Ollama on exFAT and
  NTFS mounts, `agent_inbox` writes as UID 1000 through drvfs/exFAT,
  git inside the vault on those filesystems, model load speed through
  `/mnt/<letter>`, WSL2's virtual disk on non-NTFS drives, the canary
  test on the real stack, `bootstrap.ps1` on a clean Windows VM, each
  connector against its real app.

---

## 11. What the system protects, and what it cannot

Shown in the UI's help panel and in the README, in these words or
close to them.

| Risk | Protected by | Strength |
|---|---|---|
| A tool reads files outside the vault (your disk, other projects) | It runs in a container that only has granted folders mounted | Strong |
| A tool reads a space it was not given | Not mounted / refused by the gateway | Strong (containers, gateway); none for plain-folder tools |
| A tool changes or deletes vault content | Read-only mounts; the only writable place is `agent_inbox`; git history | Strong |
| A cloud AI receives local-only data | Grants to cloud tools on local-only spaces are refused | Strong for what we control |
| A tool reads your logins or keys | Only its own credentials are mounted; `~/.secrets` is never in the vault or repo | Strong |
| A web page attacks the local UI | Loopback only, per-launch token, Host and Origin checks, fixed actions | Strong |
| Agents write to an empty folder because the drive is unplugged | The `.ai-env-data` marker check | Strong |
| A cloud AI keeps what it was allowed to read | Nothing we can do; it is sent to the provider | **Not protected.** Choose labels accordingly |
| A tool repeats a granted file's content into its replies or the inbox | Inbox review before anything moves into a space | Partial |
| An app installed directly on Windows/macOS reads files on its own | Outside our control; connect it through the gateway and do not give it the folder | **Not protected** |
| Someone with your unlocked machine, or an unencrypted external drive | Disk encryption (BitLocker, LUKS) | Up to the host |
| Being in the `docker` group is root-equivalent on the host | The UI never touches the Docker socket; noted in setup | Known trade-off |

---

## 12. Decisions to take (recommendation first)

1. **Config format for spaces, tools and grants:** plain line files
   (recommended: bash and Python read them without a parser, people
   can edit them) vs YAML.
2. **Gateway implementation:** official MCP Python SDK in its own
   container (recommended) vs a stdlib-only server.
3. **Isolation unit:** one container per tool, as today (recommended:
   simplest and strongest) vs one shared container with mounts chosen
   per launch.
4. **Default preset for new installs:** `general` (recommended, matches
   "for any kind of work") vs `developer` (today's set). Existing
   installs keep their layout either way.
5. **Windows one-click Docker:** native docker-ce inside WSL
   (recommended, and needed for the portable drive) vs Docker Desktop.
6. **Order of Phases 5 and 6:** backends before the UI (local
   unrestricted models sooner) vs UI before backends (the browser front
   door sooner). Recommended: UI dashboard (6.1, 6.2) first, then 5,
   then the rest of 6.
