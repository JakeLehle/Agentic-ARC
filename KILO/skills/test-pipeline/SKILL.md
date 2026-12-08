---
name: test-pipeline
description: Verify a pipeline project works, in tiers from cheap to expensive. The tiers are static checks, Snakemake lint and dry run, a tiny-data end-to-end run, then an optional full run via sbatch. Report evidence. Use when asked to test/check/verify a project or a change, after modifying a rule/script/env, before a release, or before declaring any task done. These projects have no unit-test suite, so this is the test.
---

# Test a pipeline

Never claim something works unless you ran it. Go tier by tier and stop at the first tier that fails.

## Setup

1. `brain_context` (project). Memory may already hold the test data location, env name and known issues.
2. Activate the project env (`conda env list`, then `conda activate <env>`). If the CLI isn't installed,
   run `pip install -e .` inside that env only.
3. Note `git rev-parse --short HEAD` and `git status --short`, so you know what you're testing.

## Tier 0: static (seconds)

```bash
python -m py_compile cli/*.py snakemake_wrapper/scripts/*.py
ruff check --select F,E9 . 2>/dev/null || python -m pyflakes . 2>/dev/null   # undefined names, syntax
python -c "import yaml,glob;[yaml.safe_load(open(f)) for f in glob.glob('**/*.y*ml',recursive=True)]"
<Project> --help && <Project> create-config --help
```

Then check **consistency**. These are real bugs in these repos, not nitpicks:
- The version is the same in `setup.py`, `pyproject.toml` and `cli.py` `version_option`.
- Every path, file and command named in the README exists (`ls` it).
- The package data globs cover every `Snakefile`, `scripts/*.py`, `envs/*.yaml` and `rules/*.smk`.
- Each tool a script calls is in that rule's `envs/*.yaml` (see `conda-envs`).
- Each config key a script reads is written by `create_config` and present in the template.

## Tier 1: Snakemake structure (seconds)

```bash
<Project> create-config <args> /work/$USER/tmp/<proj>-test/config.yaml   # or a saved test config
snakemake -s snakemake_wrapper/Snakefile --configfile <cfg> --lint
snakemake -s snakemake_wrapper/Snakefile --configfile <cfg> -n -p     # dry run: DAG + commands
snakemake -s snakemake_wrapper/Snakefile --configfile <cfg> --dag | head -50
```

Also run `<Project> run-config <cfg> --dry-run`, which exercises the CLI path too.

## Tier 2: tiny data end-to-end (minutes)

- Use the repo's bundled test input (SRAscraper: `cli/gds_result.txt`, which should be trimmed to
  one small series), or make a fixture in `tests/data/` (check whether it's git-ignored first):
  ```bash
  zcat big_R1.fastq.gz | head -n 400000 | gzip > tests/data/S1_R1.fastq.gz   # 100k reads
  ```
- Point outputs to a scratch directory under `/work/$USER/tmp/<proj>-test/`, never over real results.
- If it takes more than ~10 minutes or needs real memory (Cell Ranger, popV, Kraken2), run it as an
  `sbatch` job (`slurm-jobs`) and keep working while it runs.
- Check the **outputs**, not just the exit code: the expected files exist and are not empty,
  `master_summary`/multiqc says what you expect, and the logs have no `ERROR`/`Traceback`.
  Check the validated sample count.

## Tier 3: full run (hours), only when the user asks

Submit via `sbatch` with realistic resources. Record the job ID in progress.md, report how to
monitor it, and don't wait idle.

## Optional: add real tests

Pure functions (config building, pickle parsing, filename/read-type mapping, QC threshold math)
deserve `pytest` tests in `tests/`. Offer to add them. ClusterCatcher's `pyproject` already points
`testpaths` at `tests/`.

If `test-driven-development` is installed and the project has a test suite, write the failing
test first for new logic. `ponytail-audit` (if installed) gives a repo-wide risk ranking as an
extra tier.

## Report

| Tier | Check | Result | Evidence |
|---|---|---|---|
| 0 | py_compile | pass | 24 files |
| 0 | README paths | fail | `snakemake_wrapper/create_config.py` doesn't exist (it's `cli/create_config.py`) |
| 1 | dry run | pass | 14 jobs |
| 2 | tiny data | not run | needs Cell Ranger reference |

Then: save working test commands and the fixture location to brain (`project`), save new failures
as `gotcha`, put open bugs in TASKS.md, and do the `session-handoff` at the end.

If `verification-before-completion` is installed, apply it before any "done", "fixed" or
"passing" claim: the evidence is the command and its output, not a summary of them.
