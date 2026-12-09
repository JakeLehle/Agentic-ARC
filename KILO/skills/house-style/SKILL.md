---
name: house-style
description: The user's coding and documentation conventions, drawn from their repos (Agentic-ARC, SRAscraper, ClusterCatcher). Follow when writing or editing Python scripts, bash scripts, Snakefiles, config files, READMEs or commit messages in the user's projects, so new code reads like theirs.
---

# House style

## Python (pipeline scripts)

- Shebang plus a module docstring at the top: title, what the script does as a **numbered list of
  steps**, usage (Snakemake and standalone), and requirements.
- Section banners divide the file:
  ```python
  # =============================================================================
  # CELL RANGER VALIDATION
  # =============================================================================
  ```
- Functions get docstrings that explain **why**. Put `CRITICAL:` on non-obvious invariants
  (e.g. "order of original files matches the _1/_2 split order").
- Use the `logging` module with timestamps, plus a FileHandler on `snakemake.log[0]`. Messages carry
  a bracket tag for the step: `[10x CONVERT] ...`, `[SDL] ...`, `WARNING: ...`.
- Prefer graceful degradation with clear warnings and fallbacks over crashing the whole run. But a
  failure must be **visible** in the log and in a status or summary file, never silently swallowed.
- Network calls get retries, timeouts and a pause between attempts.
- Config values come from config or params. No magic numbers buried in the code.
- `os.makedirs(..., exist_ok=True)`, `os.path.join`/`pathlib`, `matplotlib.use("Agg")`.
- Keep the existing style. Don't reformat whole files. Make surgical edits.

## Bash

- Header block: script name, a one-line purpose, a usage block with every flag, and where its
  settings come from.
- `set -uo pipefail`. Shared helpers (`say`/`ok`/`warn`/`bad`) live in a sourced `lib_*.sh`.
- **Idempotent** (safe to re-run), with read-only `--check` / `--status` modes.
- Comments explain **why**, including the trap avoided ("screen starts a fresh shell, so...").
- Fail loudly with the fix in the message (`bad "..."; warn "fix: ..."`).
- Zero-dependency where possible. Config is a flat YAML-ish file; values are never `eval`'d.

## Config and CLI

- One config file per run. `create-config` writes it with sensible defaults from `optionals.yaml`,
  and the user edits it. `run-config` executes it. `--dry-run` is always available.
- Template configs are heavily commented, with `# <REQUIRED>` markers and banner sections.
- click commands: lowercase arguments, `help=` text on every option, and an example in the group docstring.

## README structure

Title + one-line purpose -> Overview / Key features -> Architecture diagram -> Requirements ->
Installation (clone, `conda env create -f environment.yml`, `pip install .`) -> Quick start ->
Detailed usage -> Config reference tables -> Output structure tree -> Troubleshooting (symptom ->
cause -> fix tables) -> Citation.
Every command in a README must work exactly as written. When code changes paths, flags or names,
update the README in the same commit.

## Companion skills (use them when installed)

- `ponytail`: limits **scope**: nothing unrequested, reuse what exists, no new dependency for a few lines.
  It never overrides **form**: docstrings, section banners, comments that explain why, and graceful
  fallbacks stay.
- `humanizer`: for prose people read (README sections, docs, PR descriptions). Not for code,
  commit subjects or memory-bank notes, which stay terse.
- `diagram-design`: README architecture and data-flow diagrams, saved as `docs/diagrams/<name>.html`.
  Run its geometry check. If its browser preview can't run here, say "not visually reviewed".

## Versions and commits

- Bump the version in **all** places together (`setup.py`, `pyproject.toml`, `cli.py`
  `version_option`).
- Releases are branches named by version (`v1.4.3`) and merged by PR.
- Commit messages: short imperative summary, e.g. `fix: add samtools to fastq_download_and_qc env`.
  Never commit data, results, `.snakemake/` or secrets.
