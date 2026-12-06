# Quick test — v18.5 on a real install

**About 15 minutes. Run every command in the WSL shell, as your normal
user. Each step says what you should see; if you see something else,
stop there and note the output.**

Placeholders used below:

- `<repo>` is the unzipped `v18.5_ai_env_proj` folder.
- `~/workspace` is the workspace root. If yours lives somewhere else,
  use that path instead.

Nothing here touches the vault, the models, the logins or
`~/.secrets`. Steps 1 to 5 are the quick test. Steps 6 and 7 take
longer and can wait.

## 1. Stage the new scripts

```bash
cp <repo>/scripts/setup.sh <repo>/scripts/setup.bats ~/workspace/infrastructure/bootstrap/
cd ~/workspace
```

## 2. Upgrade, dry run (changes nothing)

```bash
bash infrastructure/bootstrap/setup.sh --upgrade --dry-run
```

The first run calls `setup.sh` directly, because the installed
`run.sh` has no `upgrade` target yet.

**Expect:**

- a list of files, most marked `current:`;
- `would replace:` for `run.sh`, `health_check.sh`, `ollama.yaml`,
  `tasks.json` and the infrastructure `.gitignore`;
- a last line starting with
  `== Upgrade plan (dry run, nothing was changed):`.

**If a file is marked `EDITED:`** it was changed by hand at some
point (the Dockerfiles patched by `fix-ddgs-uv.sh` are likely). That
is fine: it will be left alone in the next step.

**If you see `no install found`**, the workspace root is not
`~/workspace`. Run it as
`INIT_WORKSPACE_ROOT=<your root> bash <your root>/infrastructure/bootstrap/setup.sh --upgrade --dry-run`.

## 3. Upgrade for real

```bash
bash infrastructure/bootstrap/setup.sh --upgrade
```

**Expect:**

- the same files now marked `replaced:`, each with
  `(old one kept as <name>.bak)`;
- a summary line `== Upgrade: N replaced, ...`;
- `Compose files changed.` with the note about restarting containers;
- `Committed in the infrastructure repo`.

**Check it took:**

```bash
infrastructure/scripts/run.sh upgrade --dry-run
```

**Expect:** `0 to replace, 0 to create`. Any `edited by you` count is
the same as in step 2. This also proves the new `run.sh upgrade`
target works.

For each file marked `EDITED:` (if any), compare and decide:

```bash
diff -u <file> <file>.new
```

## 4. Ollama is on this machine only

Recreate the container so it picks up the new port setting, then
check it:

```bash
infrastructure/scripts/run.sh ollama_down
infrastructure/scripts/run.sh models
docker port compose-ollama-1 11434/tcp
```

**Expect:** the model list, then exactly `127.0.0.1:11434`.

**If it still shows `0.0.0.0:11434`:**
`docker rm -f compose-ollama-1`, then `run.sh models` again.

```bash
infrastructure/scripts/run.sh health
```

**Expect** in the "Ollama network binding" section:

- `OK    compose/ollama.yaml publishes on loopback unless OLLAMA_BIND is set`
- `INFO  configured binding: 127.0.0.1 (this machine only)`
- `OK    running Ollama container publishes on the configured address (live: 127.0.0.1; ...`

and zero failures at the end.

## 5. Nothing that used Ollama broke

1. **From WSL:** `curl -s http://127.0.0.1:11434/api/tags | head -c 200`
   prints JSON with your models.
2. **Hermes chat:** start your usual target (for example
   `infrastructure/scripts/run.sh hermes`), send one message, get an
   answer from the local model.
3. **Windows Hermes app:** open it and confirm it still connects to
   the dashboard.
4. **Optional, from another machine on the LAN:**
   `curl http://<laptop-ip>:11434/api/tags` should now fail to
   connect. That is the point of the change.

The desktop's own Ollama (`ollama.exe` on Windows) is not part of this
stack and is not affected.

## 5a. Sign-in check

```bash
infrastructure/scripts/run.sh auth
```

**Expect:** `OK` for Claude Code and for Codex, and one more `OK` line
for each Hermes container that is running.

**If Claude Code shows `FAIL`:** `infrastructure/scripts/run.sh login claude`,
open the link it prints, sign in, paste the code back. It re-checks
on its own. If a running Hermes container still shows `FAIL`
afterwards: `run.sh down`, start it again, `run.sh auth` once more.

## 5b. The new report and status commands

```bash
cp <repo>/scripts/init.sh <repo>/scripts/init.bats ~/workspace/init/
bash ~/workspace/init/init.sh --check --json | python3 -m json.tool | head -12
bash ~/workspace/init/init.sh --yes; echo "exit code: $?"
infrastructure/scripts/run.sh status
```

**Expect:** the JSON starts with `"schema": 1` and has
`"all_ok": true`; `--yes` prints "All green" and `exit code: 0`
(nothing to do on a working install, so it changes nothing);
`status` lists your running containers, the models, and health with
0 failed.

**If `--yes` ends with `NEEDS YOU` and exit code 3:** it found
something a person has to do and printed the command. That is the
mode working as designed; do the step and run it again.

## 6. Full test suite (a few minutes)

```bash
infrastructure/scripts/run.sh check_all
```

**Expect:** health with zero failures, drift with `0 drifted or
missing`, then the bats run with all 243 tests passing.

`check_all` stops at the first failing part. If you kept a
hand-edited file in step 3, drift reports it and the tests do not
run; run them on their own with `infrastructure/scripts/run.sh test`.

## 7. Later, when convenient

- **Disk line.** `infrastructure/scripts/run.sh update claude` (a full
  rebuild, several minutes). Near the top, expect either
  `disk: NN GB free for Docker (...)` or, under 10 GB, a `WARNING`
  that points at `run.sh docker_clean`. The rebuild runs either way.
- **Address check before pushing.** From `<repo>`:
  `bash scripts/check-addresses.sh`. In the local project it lists
  six lines (the desktop's address in three notes). In the public
  copy, with placeholders, expect
  `no machine-specific addresses found`.
- **CI.** Push to GitHub and open the Actions tab. Three jobs: `lint`,
  `addresses`, `tests`. A red `lint` on the first run most likely
  means shellcheck found errors in older scripts; a red `tests` most
  likely means a test that needs a real machine. Note which, and
  nothing else needs doing right away.

## Undo

The upgrade made one commit in the infrastructure repo and left a
`.bak` beside every file it replaced.

```bash
cd ~/workspace
git -C infrastructure revert --no-edit HEAD        # every replaced file under infrastructure/
cp .vscode/tasks.json.bak .vscode/tasks.json       # the one replaced file outside that repo
infrastructure/scripts/run.sh ollama_down          # then start any target again
```

## Clean up when you are happy

```bash
cd ~/workspace
find infrastructure .vscode -name '*.bak' -print   # look first
find infrastructure .vscode -name '*.bak' -delete
```

Delete each `.new` once you have merged or rejected it.

## What to report back

For any step that did not match: the step number and the output of
that command. For step 2, the full list of `EDITED:` lines is useful
even when everything else is fine.
