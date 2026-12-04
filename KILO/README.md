# KILO/ — what gets installed into Kilo

Reference for this folder. Setup and the bigger picture are in the [main README](../README.md),
under setup step 6 and [Skills and long-term memory](../README.md#skills-and-long-term-memory).

| File | Installed to | By |
|---|---|---|
| `kilo.example.jsonc` | `~/.config/kilo/kilo.jsonc` | you, once (setup step 5): `cp`, or merge by hand |
| `skills/<name>/` | `~/.kilo/skills/<name>/` | `SCRIPTS/install_kilo_kit.sh` |
| `mcp/brain/brain_server.py` | `~/.kilo/mcp/brain/brain_server.py`, registered as `mcp.brain` in `kilo.jsonc` | `install_kilo_kit.sh` |
| `AGENTS.global.md` | a marked block in `~/.config/kilo/AGENTS.md` | `install_kilo_kit.sh` |

Edit files **here** and re-run the installer. Installed copies are replaced, and backed up first.

## What the installer changes, and what it backs up

```bash
SCRIPTS/install_kilo_kit.sh              # install / update
SCRIPTS/install_kilo_kit.sh --check      # report what would change, change nothing
SCRIPTS/install_kilo_kit.sh --uninstall  # remove skills + server; keep DB and config
```

- **Skills.** Unchanged skills are skipped. Changed ones are moved to `~/.kilo/backups/<timestamp>/`
  and then replaced. Backups never stay inside the skills dir, because Kilo would load them as
  duplicate skills. Skills retired in earlier versions (`server-recon`, `deploy-service`, …) are
  moved out the same way.
- **`kilo.jsonc`.** The installer adds `mcp.brain` right after the opening `{`, and adds the missing
  `brain_*` keys to your existing `permission` block, without changing your existing values. Comments are
  preserved. The original is copied to `kilo.jsonc.bak-<timestamp>`, and the edited file must
  re-parse with every other key unchanged, or nothing is written. If the file already has an `mcp`
  section, or doesn't parse, the installer changes nothing and prints what to paste in.
  A plain `kilo.json` is merged as JSON.
- **`AGENTS.md`.** The block between the `kilo-agent-kit:begin`/`end` markers is inserted or
  refreshed. Anything outside the markers is yours.
- **Python.** The server runs under `/usr/bin/python3` when that's 3.6+, so conda changes can't break it.
  Set `brain_python` in `config.yaml` to choose another.

Settings: the "Agent kit" section of `config.yaml` (`kilo_config_dir`, `kilo_skills_dir`,
`brain_python`, `brain_db`). The environment variables `KILO_CONFIG_DIR`, `KILO_SKILLS_DIR`,
`BRAIN_PYTHON` and `BRAIN_DB` win over them.

## Skills

Each skill is `skills/<name>/SKILL.md`: YAML frontmatter (`name`, `description`), then Markdown
instructions. Kilo puts every description in the system prompt and loads the body when a task
matches, so the **description decides when a skill is used**.

Rules: `name` is lowercase letters, digits and hyphens, and must equal the folder name; the
description is at most 1024 characters. Two skills ship scripts:

- `project-onboarding/scripts/init_project_memory.sh [dir]` creates AGENTS.md, TASKS.md,
  memory-bank/ and .kilo/kilo.jsonc where they're missing (`--check` reports only).
- `hpc-environment/scripts/hpc_recon.sh` is a read-only survey of the SLURM job, storage and
  quotas, modules and conda.

Skill files are kept short (about 700 tokens each), because every session on the local models pays
for them in context.

## brain MCP server

`mcp/brain/brain_server.py`: one file, Python 3.6+ standard library only, using SQLite with FTS5
ranked search (with a LIKE fallback). MCP over stdio. Kilo starts it with each session.

| Tool (in Kilo) | Purpose |
|---|---|
| `brain_context` | briefing: cluster and tool facts, preferences, gotchas, this project, open todos, recent sessions |
| `brain_search` | ranked keyword search |
| `brain_save` | store one fact; exact duplicates merge, overlapping ones are flagged |
| `brain_update` | correct a fact by id |
| `brain_forget` | archive (soft delete; recoverable) |
| `brain_list` | browse by category or project |
| `brain_log_session` | end-of-task log: summary, outcome, changes outside the repo, next steps |

Categories: `cluster`, `tool`, `project`, `decision`, `gotcha`, `preference`, `todo`,
`session`, `note`. The old names `server` and `service` are still accepted.

It refuses private keys, GitHub/AWS/OpenAI/Anthropic/Slack tokens, JWTs, `PASSWORD=…`-style
assignments and credentials in URLs.

| Variable | Default | Effect |
|---|---|---|
| `BRAIN_DB` | `~/.local/share/kilo-brain/brain.db` | database file |
| `BRAIN_AGENT` | `kilo` (set by the installer) | label stored with each memory |
| `BRAIN_JOURNAL` | `auto` | `auto`: WAL on local disks, DELETE on NFS/GPFS/Lustre/BeeGFS; or force `wal` / `delete` |
| `BRAIN_ALLOW_SECRETS` | unset | `1` disables the secret filter (not recommended) |

Command line, against the same database:

```bash
B=~/.kilo/mcp/brain/brain_server.py
python3 $B --cli stats | context [project] | search "<words>" | list [category]
python3 $B --cli add <category> "<text>" [project]
python3 $B --cli forget <id> [--hard] | restore <id>
python3 $B --cli export > backup.json ; python3 $B --cli import backup.json
```

Any MCP client can use it. For example, Claude Code on the same node:
`claude mcp add brain --scope user -e BRAIN_AGENT=claude -- /usr/bin/python3 ~/.kilo/mcp/brain/brain_server.py`
