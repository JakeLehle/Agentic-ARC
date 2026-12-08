---
name: project-onboarding
description: Get oriented in a project/sandbox you haven't worked in before and set up its resumable memory files (AGENTS.md, TASKS.md, memory-bank/, .kilo/kilo.jsonc). Use when entering an unfamiliar repo, when a project was just cloned into /work, when asked to "look at", "explain" or "set up" a project, or when brain has nothing stored for the project.
---

# Project onboarding

## 1. Check what's known

`brain_context` with project = folder name. If `AGENTS.md` and `memory-bank/` exist, read them,
check they're still accurate, and skip to step 4.

## 2. Read (don't open data files)

In this order: `AGENTS.md` / `CLAUDE.md` -> `README.md` -> `environment.yml` and `envs/*.yaml` ->
`setup.py` / `pyproject.toml` (entry points, version) -> CLI (`cli/cli.py`) -> `Snakefile` and
`rules/*.smk` -> default `config.yaml` -> `.gitmodules` -> `git log --oneline -15` and `git status`.

Get a picture of the repo layout with `git ls-files | head -100`. Find big directories with
`du -sh */ 2>/dev/null | sort -h | tail`.
**Never `cat` data**: `*.fastq.gz`, `*.bam`, `*.h5ad`, `*.h5`, `*.pkl` or anything under
`results/`, `fastq/` or `data/`. Peek with `zcat f | head -8`, `ls -la`, or `python -c` that
prints only shapes and keys.

## 3. Summarise for the user (5-10 bullets)

Cover: purpose; entry points (CLI commands); pipeline stages; which conda env(s); inputs and outputs;
how it's meant to be tested; and anything that looks broken. Include docs that don't match the
code: README paths or file names that don't exist, versions that disagree between files.

## 4. Scaffold the memory files (if missing)

```bash
bash ~/.kilo/skills/project-onboarding/scripts/init_project_memory.sh .
```

This only creates files that are missing; it never overwrites. It creates `AGENTS.md`,
`TASKS.md`, `memory-bank/progress.md`, `memory-bank/decisions.md` and `.kilo/kilo.jsonc`
(project permissions). It also warns if data or `.snakemake/` aren't git-ignored.

Then **fill in `AGENTS.md`** from what you learned: current state (3-4 sentences), how to run,
how to test, conda env names, and the "Don't read" list (data and results directories).
Keep it under ~60 lines. Every session pays for it in context.

If `CLAUDE.md` exists, reference it from `AGENTS.md` rather than duplicating it.

If the project has no `eval/tasks/`, offer to add a few repeatable agent tasks:
`~/Agentic-ARC/SCRIPTS/eval_agents.sh --init .` (see the Agentic-ARC README, "Evaluating agents").

## 5. Save to brain

One `brain_save` (category `project`) each for: purpose + location; how to run it; its env name(s);
where its test data lives. Mark anything you haven't run as "unverified".

Kilo caches project config when it opens a workspace, so tell the user to restart the session
after `.kilo/kilo.jsonc` is created.
