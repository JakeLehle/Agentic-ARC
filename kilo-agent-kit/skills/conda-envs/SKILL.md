---
name: conda-envs
description: Create, update, repair and verify conda environments for a project, both the top-level environment.yml and per-rule Snakemake envs (envs/*.yaml). Use when an env fails to solve or build, a tool or import is missing at runtime, versions conflict, a new dependency is needed, or before running a pipeline in a fresh env. The user runs everything in conda envs (no Docker).
---

# Conda environments

## Rules

- **One env per project**, defined in the repo (`environment.yml`). Per-rule envs live in
  `snakemake_wrapper/envs/*.yaml` and are built by `snakemake --use-conda`.
- Never touch `base` or `agentic-arc`. Never `pip install --user`.
- Don't modify a working env in place for an experiment. Build `<name>-test` from an edited copy
  of the yml, prove it works, then update the real yml.
- The **yml file is the source of truth**. Any package you add by hand must also be added to the yml.
- Keep channels `conda-forge` then `bioconda`, with `channel_priority: strict` if the user has
  it. Never add `defaults`, `anaconda` or `nodefaults` changes without asking.
- Keep the user's pins (`numpy=1.26.4`, `pandas=2.2.3`, `anndata=0.12.6`, `scanpy=1.10.4`). They
  are deliberate. Note any new pin and the reason for it in `memory-bank/decisions.md`.

## Create or update

```bash
mamba env create -f environment.yml -n <name>-test   # mamba if available, else conda
conda activate <name>-test
pip install -e .                                     # if the project has setup.py/pyproject
```

Solving is slow and heavy. If it takes more than a few minutes, run it as a small `sbatch` job
(`slurm-jobs`) instead of waiting idle. For GPU/CUDA packages solved on a node with no GPU,
prefix the command with `CONDA_OVERRIDE_CUDA=12.9`.

## Verify (an env isn't done until this passes)

1. **Imports**: `python -c "import scanpy, anndata, pandas; print(scanpy.__version__)"` for the
   project's key modules.
2. **CLI tools that scripts shell out to.** Search the scripts for `subprocess` and `shell:` calls
   and check each tool is in **that rule's** env:
   ```bash
   grep -ohE '\["[A-Za-z0-9_.-]+"' snakemake_wrapper/scripts/<script>.py | sort -u
   conda run -n <env> which samtools fastqc multiqc
   ```
   A tool used in a script but missing from its `envs/*.yaml` is a real bug, even if the script
   catches the error and carries on.
3. **Entry point**: `<Tool> --help` works (the click CLI installed by `pip install -e .`).
4. `snakemake --version` matches what the code expects (see `snakemake-pipelines`).

## When a solve fails

1. Read the conflict lines. Usually one pin conflicts with a new package or a Python version.
2. Check the obvious causes: Python upper bounds (`python>=3.10,<3.11`), `setuptools<70` vs
   newer packages, pip-only packages (popv, cytotrace2-py) that need `- pip:` and must come last.
3. Change **one** pin at a time, and record why.
4. A wrong build (CPU vs CUDA) gets fixed with a build-string pin: `pkg[build='cuda_129*']`.
5. A per-rule env that keeps failing is smaller to solve than the big top-level env. Move the
   heavy dependency there.

## Snakemake-managed envs

- They are built under the `--conda-prefix` (SRAscraper uses `snakemake_wrapper/conda`, otherwise
  `.snakemake/conda/`). Editing a yaml makes Snakemake build a new env (keyed by hash) on the next run.
- To pre-build without running: `snakemake --use-conda --conda-create-envs-only -c1 --configfile <cfg>`.
- To debug inside the exact env a rule used: find it with `ls -t .snakemake/conda/*.yaml`, then
  `conda activate <that dir without .yaml>`.
- Trim GUI and dev tools (firefox, pyqt, jupyterlab, spyder) from **pipeline** rule envs. They
  slow solves and add nothing to batch runs. Ask before removing them from the top-level env.

## Record

- `brain_save` (`tool`): the env name, what it's for, its Python version, and solve gotchas with
  their fix (exact error text).
- Export a lock for reproducibility once it works: `conda env export --no-builds -n <env> > envs/<env>.lock.yml`
  (commit only if the user wants locks in the repo).
