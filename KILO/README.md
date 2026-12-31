# KILO/ — what gets installed into Kilo

Reference for this folder. Setup and the bigger picture are in the [main README](../README.md),
under setup step 6 and [Skills and long-term memory](../README.md#skills-and-long-term-memory).

| File | Installed to | By |
|---|---|---|
| `kilo.example.jsonc` | `~/.config/kilo/kilo.jsonc` | you, once (setup step 5): `cp`, or merge by hand; later models: `install_kilo_kit.sh --models` |
| `skills/<name>/` | `~/.kilo/skills/<name>/` | `SCRIPTS/install_kilo_kit.sh` |
| `mcp/brain/brain_server.py` | `~/.kilo/mcp/brain/brain_server.py`, registered as `mcp.brain` in `kilo.jsonc` | `install_kilo_kit.sh` |
| `AGENTS.global.md` | a marked block in `~/.config/kilo/AGENTS.md` | `install_kilo_kit.sh` |
| `agents/*.md` | `~/.config/kilo/agents/` | `install_kilo_kit.sh`; agents it installed before (phone-plan, plan) are removed |
| `plugin/*.ts` | `~/.config/kilo/plugin/` | `install_kilo_kit.sh`, each unless its switch is `false` in config.yaml (`kilo_dev_loop`, `kilo_progress_check`, `kilo_walltime`) |
| `third_party.lock` + `patches/` | selected sources' skills into `~/.kilo/skills/` | `install_kilo_kit.sh` (`kilo_third_party:` in config.yaml) |
| `eval-template/` | a project's `eval/` | `SCRIPTS/eval_agents.sh --init <project>` |

Edit files **here** and re-run the installer. Installed copies are replaced, and backed up first.

## What the installer changes, and what it backs up

```bash
SCRIPTS/install_kilo_kit.sh              # install / update
SCRIPTS/install_kilo_kit.sh --check      # report what would change, change nothing
SCRIPTS/install_kilo_kit.sh --uninstall  # remove skills + server; keep DB and config
SCRIPTS/install_kilo_kit.sh --models     # add kilo.example.jsonc's models that kilo.jsonc lacks
SCRIPTS/install_kilo_kit.sh --drop-model ollama/NAME   # remove one model from kilo.jsonc's list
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
body is the system prompt. Two ship, both `mode: subagent`, used by the `dev-loop` skill:

| Agent | Returns | May not |
|---|---|---|
| `planner` | a plan: steps with file names, pass/fail checks, risk, open questions | edit, save memories, launch agents, commit, install, submit jobs |
| `reviewer` | `VERDICT: PASS`, `FIX` or `BLOCKED`, each check's result, defects with line and trigger | the same |

Neither names a model, so they use the session's. Their `permission` block wins over the project's
where both match. Commands neither mentions follow the project's rules. The installer tracks its
files in `~/.kilo/agents.manifest` and touches no others.

## Plugin

`plugin/dev-loop.ts` runs inside Kilo (tested with 7.8.40), tracked in `~/.kilo/plugins.manifest`:

- **Session start:** runs `brain_server.py --cli context <repo> --max-chars 12000` once and adds the
  result to the main session's instructions. It is not refreshed during the session, so the prompt
  cache stays valid. If it fails, the instructions say so and the agent calls `brain_context`.
- **Session goes idle:** if at least 2 code files or more than 20 lines changed since the last
  `reviewer` run, sends a `[dev-loop]` message. At most 2 per user message; none after stop or an error.
  `.md`, `.txt`, `.csv`, `.kilo/` and `memory-bank/` don't count.
- **Compaction:** asks the summary to keep the plan file and the unreviewed files.

The limits are constants at the top of the file. Counts live in memory, so a Kilo restart clears them.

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


### Writing skills: `jakes-voice`, `learn-my-voice`

Vendored from Jake's Claude plugin `jakes-writing-voice` 0.1.0 (MIT; its third-party credits are
in `skills/jakes-voice/THIRD_PARTY_NOTICES.md`). Changes for Kilo: paths point at the skill
folder, the live profile is `~/.kilo/jakes-voice/voice-profile.md`, approvals use the `question`
tool, and .docx output goes through pandoc when it exists, since Kilo has no docx skill.

- The scripts (`skills/jakes-voice/scripts/`) need Python 3.8+. The `agentic-arc` env provides
  it (`ENV/agentic-arc.yml`); Arc's `/usr/bin/python3` is 3.6.
- `learn-my-voice` writes only the live profile, never the installed copy, so reinstalling
  keeps what it learned. Copy that file to `~/.claude/jakes-writing-voice/` to share it with
  the Claude plugin, or fold it into `skills/jakes-voice/shared/voice-profile.md` here.
- To take a newer plugin version: copy its `shared/` and `scripts/` over these, re-apply the
  path edits in the two `SKILL.md` files, and re-run the installer.

## brain MCP server

`mcp/brain/brain_server.py`: one file, Python 3.6+ standard library only, using SQLite with FTS5
ranked search (with a LIKE fallback). MCP over stdio. Kilo starts it with each session.

| Tool (in Kilo) | Purpose |
|---|---|
| `brain_context` | briefing: cluster and tool facts, preferences, gotchas, this project, open todos, recent sessions |
| `brain_search` | ranked keyword search |
| `brain_save` | store one fact, with `evidence`; `supersedes: <id>` archives the fact it replaces. Exact duplicates merge, overlapping ones are flagged |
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

Version 1.2.0 adds the `evidence` and `superseded_by` columns the first time it opens an older
database. Existing entries are unchanged, and an older server can still use the file.

Command line, against the same database:

```bash
B=~/.kilo/mcp/brain/brain_server.py
python3 $B --cli stats | context [project] [--max-chars N] | search "<words>" | list [category]
python3 $B --cli add <category> "<text>" [project]
python3 $B --cli forget <id> [--hard] | restore <id>
python3 $B --cli export > backup.json ; python3 $B --cli import backup.json
```

Any MCP client can use it. For example, Claude Code on the same node:
`claude mcp add brain --scope user -e BRAIN_AGENT=claude -- /usr/bin/python3 ~/.kilo/mcp/brain/brain_server.py`
