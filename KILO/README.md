# KILO/ — what gets installed into Kilo

Reference for this folder. Setup and the bigger picture are in the [main README](../README.md),
under setup step 6 and [Skills and long-term memory](../README.md#skills-and-long-term-memory).

| File | Installed to | By |
|---|---|---|
| `kilo.example.jsonc` | `~/.config/kilo/kilo.jsonc` | you, once (setup step 5): `cp`, or merge by hand; later models: `install_kilo_kit.sh --models` |
| `skills/<name>/` | `~/.kilo/skills/<name>/` | `SCRIPTS/install_kilo_kit.sh` |
| `mcp/brain/brain_server.py` | `~/.kilo/mcp/brain/brain_server.py`, registered as `mcp.brain` in `kilo.jsonc` | `install_kilo_kit.sh` |
| `AGENTS.global.md` | a marked block in `~/.config/kilo/AGENTS.md` | `install_kilo_kit.sh` |
| `agents/phone-plan.md` | `~/.config/kilo/agents/phone-plan.md` | `install_kilo_kit.sh` (always) |
| `agents/plan.md` | `~/.config/kilo/agents/plan.md` (overrides the built-in Plan agent) | `install_kilo_kit.sh` with `kilo_plan_override: true` |
| `third_party.lock` + `patches/` | selected sources' skills into `~/.kilo/skills/` | `install_kilo_kit.sh` (`kilo_third_party:` in config.yaml) |
| `eval-template/` | a project's `eval/` | `SCRIPTS/eval_agents.sh --init <project>` |

Edit files **here** and re-run the installer. Installed copies are replaced, and backed up first.

## What the installer changes, and what it backs up

```bash
SCRIPTS/install_kilo_kit.sh              # install / update
SCRIPTS/install_kilo_kit.sh --check      # report what would change, change nothing
SCRIPTS/install_kilo_kit.sh --uninstall  # remove skills + server; keep DB and config
SCRIPTS/install_kilo_kit.sh --models     # add kilo.example.jsonc's models that kilo.jsonc lacks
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

## Third-party sources

`third_party.lock` has one line per source: `name url commit licence kind path...`. The commit
is always a full 40-character SHA. `kind skill` paths are skill folders; a lone `SKILL.md` is
installed as a folder named after the source. `kind app` (colibri) is built by its own script.

- **Install.** For each name under `kilo_third_party:`, the installer fetches the pinned commit
  into the cache (or reuses it) and verifies it. It then copies the listed paths to a staging
  folder, applies `patches/<name>/*.patch` there, checks each `SKILL.md`'s `name` matches its
  folder, and copies the skills in.
- **Tracking.** `~/.kilo/third_party/installed.manifest` records what came from where; a source
  removed from the list is removed on the next run.
- **Collisions.** A skill named like one of ours is refused.
- **Patches.** These are unified diffs relative to the source repo's root, made with
  `diff -u a/<path> b/<path>`. Lines before the first `---` are comments, so say why the patch
  exists. `SCRIPTS/third_party.sh --bump` re-checks them against the new commit before changing
  the lock.

Shipped patch: `diagram-design/001-short-description.patch` shortens its ~1000-character
description, which every session would otherwise carry.

## Agents

Agent files are Markdown with YAML frontmatter (`description`, `mode`, `permission`, ...). The
body is the system prompt. `phone-plan` may read everything but edit only `.kilo/plans/*.md` and
`TASKS.md`. It may run read-only commands, ask questions, and call `plan_exit`. Kilo injects a
hard-coded "ask one question at a time" reminder only for an agent *named* `plan`, which is why
the phone rules live in a separately named agent by default.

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
