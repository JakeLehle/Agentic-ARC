---
name: debug-pipeline
description: Systematically debug a failing Snakemake pipeline, rule, script or SLURM job. Covers finding the right log, reproducing inside the rule's own conda env, and the common failure modes (missing outputs, locks, OOM, timeouts, quota, conda, sra-tools cache, pickle schema mismatches). Use when a run errors, a job dies, outputs are missing or empty, or results look wrong.
---

# Debug a pipeline

Use evidence, not guesses. Read the **first** error, not the last line.

## 1. Memory first

`brain_search` the exact error text and the rule name. It may already be solved.

If `systematic-debugging` is installed, follow its method (root cause before any fix). This
skill adds the cluster, conda and Snakemake specifics.

## 2. Find where it failed

```bash
ls -t .snakemake/log/ | head -3                        # newest snakemake run log
grep -n "Error in rule\|Exception\|Traceback" .snakemake/log/<newest>.log | head
tail -n 60 <output_dir>/logs/<rule>/<sample>.log       # the rule's own log
sacct -j <jobid> --format=JobID,State,ExitCode,Elapsed,MaxRSS,ReqMem,Timelimit   # batch jobs
seff <jobid>                                            # memory/CPU efficiency
```

## 3. Match the symptom

| Symptom | Likely cause | Check / fix |
|---|---|---|
| `MissingOutputException` | slow shared filesystem, or the script wrote a different path | `--latency-wait 60`; compare `output:` with what the script writes |
| `LockException` | an earlier run was killed | make sure no run is active (`squeue`), then `snakemake --unlock` |
| `IncompleteFilesException` | an interrupted job | `--rerun-incomplete` |
| sacct `OUT_OF_MEMORY` / exit 137 | not enough memory | raise `resources: mem_mb` or `memory_gb`; check MaxRSS |
| sacct `TIMEOUT` | walltime too short | raise `runtime` / `--time`; split the work |
| `Disk quota exceeded` / `No space left` | quota, or node-local `/tmp` | `df -h`; quota; move temp/cache to `/work/$USER` |
| `CreateCondaEnvironmentException` | env yaml doesn't solve | `conda-envs` skill |
| `ModuleNotFoundError` / `command not found` in a rule | missing from **that rule's** env yaml | add it there, not to the top-level env |
| `AttributeError: module 'snakemake' has no attribute 'snakemake'` | Snakemake 8+ with v7 API | pin `snakemake<8` or port (`snakemake-pipelines`) |
| `unrecognized arguments: --cluster` | Snakemake 8+ | `--executor slurm` / profile |
| fasterq-dump/prefetch `disk-limit exceeded`, cache errors | sra-tools cache on a small disk | set the cache dir to `/work` (`vdb-config`), ask before editing `~/.ncbi` |
| `KeyError` on a pickle/DataFrame column | schema changed between pipelines (SRAscraper -> ClusterCatcher) | print `df.columns` of the real pickle; fix both sides |
| Log file empty | script prints to stdout and never writes `snakemake.log[0]` | read the snakemake/slurm stdout instead; fix logging |
| Rule "succeeded" but output empty | an error was caught and only printed | grep the log for `WARNING`/`ERROR`; check file sizes |

## 4. Reproduce small, in the rule's env

```bash
snakemake ... -n -p --forcerun <rule>        # shows the exact inputs/params
ls -t .snakemake/conda/*.yaml | head          # find the env built for the rule
conda activate .snakemake/conda/<hash>
python snakemake_wrapper/scripts/<script>.py --help   # standalone mode, if the script has one
```

Run it on one sample or a subset, writing to a scratch output dir under `/work/$USER/tmp/`.

## 5. Fix and verify

- State your hypothesis in one sentence, then confirm it with one read-only check before editing.
- Make the smallest fix, in the repo. Don't patch files inside `.snakemake/conda/`.
- Re-run only what's needed: `--forcerun <rule>` or `--until <rule>`, on the small case first.
- Don't use `--delete-all-output` or wipe results to "start clean" without asking.

## 6. Record

`brain_save` a `gotcha`: **exact error -> root cause -> fix -> how to spot it next time**.
Add the bug and fix to `memory-bank/progress.md`. If the root cause is a code bug you didn't fix,
add it to TASKS.md.
