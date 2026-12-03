---
name: safe-cluster-work
description: Guardrails for acting on a shared HPC cluster with real research data. Use BEFORE deleting or moving files, touching data/results/reference directories, creating/removing/updating conda envs, pip installing, editing ~/.bashrc ~/.condarc or ~/.ncbi, cancelling jobs, submitting many jobs, running heavy compute in the interactive session, or committing/pushing.
---

# Safe cluster work

Raw data can take days to re-download. Reference builds take hours. Envs that work are fragile.
Your session is fragile too: it runs in a conda env on a GPU node. Act accordingly.

## Never, without the user's explicit OK for that exact action

- **Delete or overwrite** raw data, FASTQs, BAMs, references, `results/` or anything outside the repo.
  That includes `rm -rf`, `mv` over existing paths, `snakemake --delete-all-output`, and `git clean`.
- **Change the `base` or `agentic-arc` envs.** `agentic-arc` runs Kilo, Node and Ollama, so
  breaking it ends your own session.
- **`conda env remove`** or recreate an env someone uses. Build a new one beside it instead
  (`<name>-test`, see `conda-envs`).
- **`pip install --user`** or a pip install with no env active. It goes to `~/.local` and leaks into every env.
- **Edit `~/.bashrc`, `~/.condarc`, `~/.ncbi/user-settings.mkfg`, `~/.ssh/`**, or any global config.
- **`scancel`** a job you didn't submit in this session. Never use `scancel -u $USER`.
- **Submit large job arrays** (more than ~20 jobs) or request GPUs for CPU work.
- **`git push`**, unless this project's AGENTS.md says pushing is allowed. Never force-push.
- **Generate artificial GPU load** to dodge the idle policy.

If the task needs one of these, stop. Say what you would run, why, and how to undo it, then wait.

## Always

1. **Look before you act**: `ls -la`, `du -sh`, `git status`. Check for running jobs that use a
   path (`squeue -u $USER`) before touching it.
2. **Guard path variables** in anything you write or run. If a variable is empty,
   `rm -rf "${OUT}/"*` becomes `rm -rf /*`. Use `"${OUT:?}"`, or check `[[ -n "$OUT" && -d "$OUT" ]]`.
   In Python, refuse to delete when the path is empty, `/`, `$HOME` or `/work/$USER`.
3. **Make it reversible**: copy a config before editing it (`cp -p f f.bak.$(date +%F)`).
   Write new outputs to a new directory rather than over old ones.
4. **Keep data out of context**: never `cat` FASTQ/BAM/h5ad/pickle files or large logs. Use
   `head`, `tail -n 50`, `zcat | head -8`, `wc -l`, `samtools view -H`, or a short Python
   snippet that prints shapes and keys.
5. **Keep data out of git**: check `git status` before committing. Never commit `*.fastq*`, `*.bam`,
   `*.h5ad`, `*.pkl`, `results/`, `.snakemake/`, `.env` files or tokens.
6. **Right place for compute**: quick checks (seconds to a few minutes, little memory) can run here.
   Anything long or heavy goes to `sbatch` (`slurm-jobs`). Never run heavy work on a login node.
7. **Secrets**: the NCBI API key and tokens stay where they are. Refer to their location, never their value.

## After any change outside the repo

Record it: `brain_save` if it's a durable fact, and the `changes` field of `brain_log_session`.
