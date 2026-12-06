# local-agent-workspace

One central vault for your work and data, with AI tools connected to
it and each one kept isolated: an agent sees only the vault folders
mounted for it, read-only, and writes only to an inbox you review.
Today that is a Docker/WSL2 stack: local Ollama models through
Hermes (chat and dashboard), Claude Code and Codex CLI delegation,
and a direct-use tier for dev/docs/review/sandbox work, all sharing
one Obsidian vault with enforced mount boundaries.

Proven on real hardware across two machines: sandbox isolation, web
search, per-tier mount boundaries, and both Hermes delegation
mechanisms are host-verified, not just documented. See
`notes/features.md` for what is proven and what is open, and
`notes/roadmap.md` for where it is going (per-tool access grants, a
browser UI, one-click Windows setup).

---

## Support

If this project saved you time or helped you, you can support it here:

☕ https://buymeacoffee.com/QuaziBit

---

## Quick start

Make a folder, drop the scripts in it, and run init:

```bash
mkdir -p ~/workspace && cd ~/workspace    # any folder name works
# copy init.sh, setup.sh, setup.bats, init.bats, migrate_docker_backend.sh here
bash init.sh
```

One script, run first on any machine. Detects what's missing,
offers the next step, resumes where it left off. It asks once where
the workspace should live (Enter = `~/workspace`; or pass
`--dir <path>` to skip the question), builds everything there, and
copies the scripts into `<workspace>/init/`. See `notes/setup.md`
for the full walkthrough.

## What's in here

- **`notes/`** — start with `notes/readme.md`, the doc map. Routes
  by what you're trying to do rather than by file name.
- **`scripts/`** — `setup.sh` (bootstrap), `run.sh` (day-to-day
  runner), `init.sh` (first run on a new machine), `smoke_test.sh`
  (one-command check that the sandbox and search stack actually
  work on a live container).

## Status

[![ci](https://github.com/QuaziBit/local-agent-workspace/actions/workflows/ci.yml/badge.svg)](https://github.com/QuaziBit/local-agent-workspace/actions/workflows/ci.yml)

Personal project, not a production system. CI runs shellcheck, a
check for machine-specific addresses, and the bats suites on every
push; the same suites run locally with `run.sh check_all`.

## License

Code: GNU General Public License v3.0 — see `LICENSE`.
Documentation (`notes/`, this README): CC BY 4.0 — see `LICENSE-DOCS.md`.
