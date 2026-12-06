# Machine-readable interfaces

What a front end (the web UI, the Windows bootstrap, a script of your
own) can rely on. Everything here is produced by `init.sh` and
`run.sh`; nothing else in the project is a stable interface.

## The rules

- Every JSON document carries `"schema": 1`.
- Fields are only ever **added**. A field is never renamed, removed,
  or given a different type or meaning. Ignore fields you do not know.
- The same goes for check ids and state names: new ones may appear,
  existing ones keep their meaning.
- If something does have to break, `schema` goes up, and this file
  says what changed.
- Human-readable output (everything without `--json` or
  `--json-progress`) is **not** an interface. Its wording changes.

## `init.sh --check --json`

The setup report as one JSON object on stdout, and nothing else on
stdout. Read-only, like `--check` itself: changes nothing, always
exits `0`. Takes `--dir <path>` the same way `--check` does.

```json
{
  "schema": 1,
  "workspace_root": "/home/you/workspace",
  "root_source": "existing install",
  "wsl": true,
  "all_ok": false,
  "checks": [
    {
      "id": "credentials.claude",
      "state": "missing",
      "message": "no Claude Code credential",
      "fix": "walk the sandbox login flow (claude + codex)",
      "action": "walk_logins",
      "notes": []
    }
  ],
  "next": { "action": "walk_logins", "label": "walk the sandbox login flow (claude + codex)" }
}
```

| Field | Meaning |
|---|---|
| `workspace_root` | the workspace folder this report is about |
| `root_source` | how that folder was chosen (`--dir`, `existing install`, `default`, ...); informational |
| `wsl` | `true` when running under WSL2 |
| `all_ok` | `true` when no check is `missing` or `error` (warnings do not count) |
| `checks` | every check, in dependency order |
| `next` | the first fix `init.sh` would offer, or `null` when it has none to offer |

Each check:

| Field | Meaning |
|---|---|
| `id` | stable name of the check (list below) |
| `state` | `ok`, `missing`, `warn`, or `error` (`error` is reserved; nothing emits it yet) |
| `message` | one line for a person; wording may change |
| `fix` | what `init.sh` would do about it, or `null` |
| `action` | internal name of that fix, or `null`; the same name appears as `step` in the progress stream |
| `notes` | extra lines for a person (what to do by hand), possibly empty |

`all_ok` can be `false` while `next` is `null`: something is missing
that only a person can put right. The `notes` of that check say what.

### Check ids

`systemd.running`, `wsl.conf`, `wsl.resolv_generation`,
`wsl.interop_path`, `dns.resolves`, `dns.resolv_conf`, `dns.locked`,
`apt.mirror`, `git.identity`, `bats.installed`, `docker.backend`,
`workspace.root`, `workspace.bootstrapped`, `workspace.staged_setup`,
`credentials.claude`, `credentials.codex`, `claude.default_model`,
`hermes.provider`, `hermes.dashboard_auth`.

Not every id appears in every report: the WSL ones only under WSL,
`workspace.root` only when the chosen folder cannot be used.

## `init.sh --yes`

Unattended setup. Scans, applies the first offered fix, scans again,
and so on, without asking and without reading stdin. Add
`--dir <path>` to choose the workspace folder; without it, an
existing install or `~/workspace` is used and no question is asked.

| Exit code | Meaning |
|---|---|
| `0` | finished: everything is set up |
| `1` | error: the workspace folder cannot be used, or a fix was applied and its check still fails |
| `3` | stopped at a step that needs a person. Do what it says, then run the same command again; it resumes |

Steps that always need a person, and are reported instead of
attempted: signing in to Claude Code and Codex, `hermes setup`, the
dashboard password, a `wsl --terminate` after `wsl.conf` was written,
and a sudo password (run `sudo -v` first, or use passwordless sudo).

The git identity is set unattended when both `INIT_GIT_NAME` and
`INIT_GIT_EMAIL` are in the environment; otherwise it is a step that
needs a person.

A check that is missing and has no fix stops the run even when a
later check could be fixed, because later steps depend on earlier
ones.

Known limit: with Docker Desktop's WSL integration switched on,
`docker.backend` reports `missing` with no fix (the switch is in
Desktop's own window), so `--yes` stops there every time.

## `init.sh --yes --json-progress`

The same run, with one JSON object per line on stdout. Everything
else (the scan, the output of apt, of `setup.sh`, ...) goes to
stderr, so stdout can be read line by line.

```json
{"schema":1,"step":"fix_workspace","state":"running","message":"run setup.sh (creates the whole workspace at ...)"}
{"schema":1,"step":"fix_workspace","state":"done","message":"run setup.sh (creates the whole workspace at ...)"}
{"schema":1,"step":"walk_logins","state":"needs_user","message":"walk the sandbox login flow (claude + codex)","instruction":"Sign in (each command prints a link to open in a browser): .../run.sh login claude"}
```

| Field | Meaning |
|---|---|
| `step` | the fix being applied (the `action` of a check), a check id when the run stops at a check with no fix, or `finish` |
| `state` | `running`, `done`, `failed`, `needs_user`, `error`, or `ok` (only with `finish`) |
| `message` | one line for a person |
| `instruction` | only with `needs_user`: what the person has to do |

The last line tells how the run ended, and matches the exit code:
`finish`/`ok` with `0`, `needs_user` with `3`, `error` with `1`.
`failed` means the fix itself returned an error; the run continues to
the next scan, which decides what happens.

## `run.sh status --json`

The state of the stack as one JSON object on stdout, and nothing
else. Read-only: it starts, stops and changes nothing. Exits `0`.

```json
{
  "schema": 1,
  "workspace_root": "/home/you/workspace",
  "docker": { "reachable": true },
  "containers": [
    { "name": "compose-ollama-1", "profile": "ollama", "image": "ollama/ollama:latest", "status": "Up 2 hours" }
  ],
  "ollama": { "running": true, "bind": "127.0.0.1", "models": ["gemma4:e4b"] },
  "health": { "ok": 71, "failed": 0, "failures": [] },
  "drift": { "available": true, "checked": 34, "drifted": 0 }
}
```

| Field | Meaning |
|---|---|
| `docker.reachable` | the Docker daemon answered |
| `containers` | this stack's running containers only (names starting `compose-`); `profile` is the compose service the container belongs to |
| `ollama.running` | the stack's Ollama container is up |
| `ollama.bind` | the address its port 11434 is configured to be published on (`OLLAMA_BIND`, default `127.0.0.1`) |
| `ollama.models` | pulled models, empty when Ollama is not running |
| `health.ok`, `health.failed` | counts from `health_check.sh` |
| `health.failures` | the description of each failing check |
| `drift.available` | `false` when there is no `setup.sh` in `infrastructure/bootstrap/` to compare against |
| `drift.checked`, `drift.drifted` | generated files compared, and how many differ |

Not included: whether updates are available (finding out pulls from
the network; `run.sh update codex` checks one of them), and the
sign-in state (`run.sh auth` tests it with a real request).

`run.sh status` without `--json` prints the same information for a
person.
