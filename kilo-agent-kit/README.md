# kilo-agent-kit

Skills plus a shared long-term-memory MCP server for [Kilo Code](https://kilo.ai) agents running
inside a SLURM allocation, set up with [Agentic-ARC](https://github.com/JakeLehle/Agentic-ARC).
Built around projects shaped like SRAscraper and ClusterCatcher: a click CLI wrapping a Snakemake
workflow, with per-rule conda envs.

```
kilo-agent-kit/
├── install.sh                         idempotent installer (backs up anything it replaces)
├── mcp/brain/brain_server.py          "brain" MCP server: one file, stdlib only, Python 3.6+
├── config/AGENTS.global.md            block added to ~/.config/kilo/AGENTS.md
└── skills/
    ├── long-term-memory/              brain (cross-project) vs memory-bank (this project)
    ├── session-handoff/               progress.md + TASKS.md + commit + brain log; walltime-aware
    ├── project-onboarding/            orient in a repo; scripts/init_project_memory.sh scaffold
    ├── hpc-environment/               read-only survey; scripts/hpc_recon.sh
    ├── safe-cluster-work/             guardrails: data, envs, dotfiles, scancel, push
    ├── conda-envs/                    build, verify, and repair envs (incl. per-rule Snakemake envs)
    ├── snakemake-pipelines/           house layout, conventions, Snakemake 7 vs 8, pipeline contracts
    ├── test-pipeline/                 static -> lint/dry run -> tiny data -> sbatch, with a report
    ├── debug-pipeline/                logs, reproducing in the rule's env, symptom -> fix table
    ├── slurm-jobs/                    sbatch templates, Snakemake on SLURM, monitoring, sizing
    └── house-style/                   how the user writes Python, bash, configs and READMEs
```

## Install (once; `$HOME` is shared, so it covers every node)

```bash
tar xzf kilo-agent-kit.tar.gz && cd kilo-agent-kit
bash install.sh --dry-run    # optional preview
bash install.sh
```

| What | Where |
|---|---|
| Skills | `~/.kilo/skills/<name>/` |
| MCP server | `~/.kilo/mcp/brain/brain_server.py`, run by `/usr/bin/python3` (it survives conda changes) |
| Registration | `mcp.brain` added to `~/.config/kilo/kilo.jsonc`. **Comments are preserved.** The original is backed up as `.bak-<timestamp>`, and the edit is validated or nothing is written. |
| Permissions | `brain_*` set to `allow`, `brain_forget` to `ask` (added to your existing `permission` block) |
| Instructions | marked block in `~/.config/kilo/AGENTS.md` |
| Memory DB | `~/.local/share/kilo-brain/brain.db` |
| Backups | `~/.kilo/backups/<timestamp>/` (kept out of the skills dir so Kilo doesn't load them) |

Then start a session with `start_ai_session.sh`, check that `kilo mcp list` shows `brain`, and run:

1. *"Use the hpc-environment skill and save what you find."* This seeds the cluster facts.
2. In each project: *"Use project-onboarding on this repo."* This creates AGENTS.md, TASKS.md,
   memory-bank/ and .kilo/kilo.jsonc. Restart the session afterwards.

## How the pieces fit

| Layer | Scope | Lives in | Written by |
|---|---|---|---|
| `AGENTS.md` + `TASKS.md` + `memory-bank/` | one project's state | the repo (committed) | `session-handoff` |
| `brain` | anything another project would benefit from: Arc facts, conda fixes, Snakemake gotchas, preferences | `~/.local/share/kilo-brain/brain.db` | every skill, via `brain_save` |
| Kilo `/memory` | optional, per project | Kilo's data dir | Kilo |

The memory bank is your Agentic-ARC convention. `brain` is the cross-project layer your README
mentions as a later step, but keyword-based, so it needs no embeddings or extra services.

## Built for this environment

- **Local Qwen models with 64K-128K context.** Skills are short checklists of about 700 tokens
  each. Listing all 11 costs about 1K tokens, and MCP tool descriptions are trimmed.
- **Shared GPFS/NFS home.** SQLite's WAL mode is unsafe on network filesystems, so `brain`
  detects them and switches to rollback journaling. Override with `BRAIN_JOURNAL=wal|delete`.
- **RHEL 8.** Works with system Python 3.6 and with `LANG=C` (byte-safe UTF-8 I/O).
- **Idle-GPU policy and walltime.** The skills send long work to `sbatch`, check walltime, and
  hand off before it runs out.
- **No sudo or Docker.** Everything is conda envs. `base` and `agentic-arc` are off-limits to agents.

## brain MCP tools

`context` (briefing at task start), `search`, `save`, `update`, `forget` (soft delete),
`list`, `log_session`. Categories: `cluster`, `tool`, `project`, `decision`, `gotcha`,
`preference`, `todo`, `session`, `note`. It refuses secret values (tokens, keys, passwords).

```bash
B=~/.kilo/mcp/brain/brain_server.py
python3 $B --cli stats                     # also shows the journal mode and filesystem type
python3 $B --cli context clustercatcher    # what an agent sees for that project
python3 $B --cli search "snakemake cluster"
python3 $B --cli add preference "Pin snakemake<8 until run_config is ported"
python3 $B --cli forget 42                 # archive (--hard deletes); restore 42 undoes
python3 $B --cli export > ~/brain-$(date +%F).json
```

## Update / uninstall

Re-run `bash install.sh`. Changed skills are backed up first, and the retired web-server skills
from v1 are moved out. `bash install.sh --uninstall` removes the skills and the server, and keeps
the DB and config.
