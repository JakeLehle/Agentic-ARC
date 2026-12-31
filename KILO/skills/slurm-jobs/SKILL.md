---
name: slurm-jobs
description: Run long or heavy work as SLURM batch jobs instead of inside the interactive agent session. Covers writing sbatch scripts, running Snakemake on the cluster (v7 --cluster vs v8 executor/profile), sizing resources, monitoring with squeue/sacct/seff, and recording job IDs. Use when something takes more than ~10 minutes or needs lots of CPU/RAM, for full pipeline runs, conda env builds, downloads, or when asked to "submit", "queue", or "run on the cluster".
---

# SLURM jobs

You (the agent) run inside an interactive GPU allocation whose GPUs serve your model. Batch jobs:
- don't count against the idle-GPU policy,
- survive your session ending,
- and get the right hardware (CPU partitions for CPU work).

**Arc rule:** every job needs `--ntasks` (`-n`), and Arc counts cores with it. A job that only
sets `--cpus-per-task` is refused with "The number of tasks is left blank". Ask for cores with
`-N 1 -n <cores>`. With the Snakemake 8 SLURM executor, set the `tasks` resource to the rule's
threads.

## Before submitting

1. `brain_search "partition"`, or run `hpc-environment`. Know which partitions and accounts you can use.
2. Dry-run first (`snakemake -n`), and run the tiny-data test (`test-pipeline` tier 2).
3. Size resources from evidence: `seff <old jobid>` or memory notes in brain. Don't request maximums.
4. Never request a GPU partition unless the step actually uses a GPU.
5. Ask the user before submitting anything big (many jobs, more than 24 h, or more than ~200 GB RAM).

## A batch script (save it in the repo, e.g. `slurm/run_<what>.sbatch`)

```bash
#!/bin/bash
#SBATCH --job-name=<proj>-<step>
#SBATCH --partition=<cpu partition>
#SBATCH --nodes=1
#SBATCH --ntasks=16
#SBATCH --mem=64G
#SBATCH --time=08:00:00
#SBATCH --output=logs/slurm/%x-%j.out
set -euo pipefail
echo "[$(date '+%F %T')] start on $(hostname), job ${SLURM_JOB_ID}"
source "$(conda info --base)/etc/profile.d/conda.sh"
conda activate <project env>
<command>
echo "[$(date '+%F %T')] done"
```

Submit with `mkdir -p logs/slurm && sbatch slurm/run_<what>.sbatch`.

## Snakemake on SLURM

The safest pattern is to submit **one controller job** that runs snakemake, which then submits
each rule as its own job:

- **v7** (`snakemake --version` < 8):
  ```bash
  snakemake --configfile <cfg> --use-conda -j 20 --latency-wait 60 --rerun-incomplete \
    --cluster "sbatch -p <partition> -N 1 -n {threads} --mem={resources.mem_mb} -t {resources.runtime} -o logs/slurm/%x-%j.out"
  ```
  Rules must declare `resources: mem_mb, runtime`, or set `--default-resources mem_mb=8000 runtime=240`.
- **v8+**: `pip install snakemake-executor-plugin-slurm` in the project env, then
  `snakemake --executor slurm -j 20 --default-resources slurm_partition=<p> mem_mb=8000 runtime=240 ...`,
  or put these in a profile (`--profile profiles/slurm`).
- For small pipelines, a single job with `--cores $SLURM_CPUS_PER_TASK` is often simplest.

## Monitor (schedule it, don't sit and poll)

While a job runs, do other work. When there is none, call `schedule_wakeup` and end your turn:

- `delay`: about a tenth of the expected runtime, 5 to 60 minutes. Shorter for the first check, because jobs
  that fail usually fail early.
- `prompt`: everything the next you needs: job ID, log path, what "done" and "failed" look like, what to do
  in each case, and "if it still runs, schedule the next check".

Each check: state and last log lines, one line to the user only if something changed, then the next wakeup.
You can repeat this as often as the job needs. `cron_create` does the same at fixed times. Stop scheduling once the job has ended.

```bash
squeue -u $USER -o '%.10i %.12P %.25j %.2t %.10M %.10L %R'   # state, elapsed, time left, reason
sacct -j <id> --format=JobID,JobName,State,ExitCode,Elapsed,MaxRSS,ReqMem
seff <id>                                                     # after it finishes: was the sizing right?
tail -n 30 logs/slurm/<name>-<id>.out
```

Pending reasons: `Priority`/`Resources` (normal, it will start), `QOSMaxCpuPerUserLimit` (too many
running), `ReqNodeNotAvail` (maintenance).

## Record (jobs outlive sessions)

- Put the job ID, purpose, log path and expected outputs in `memory-bank/progress.md` and in
  `brain_log_session` `changes`.
- After completion, save the right resource sizes as a `brain_save` `project`/`tool` fact, e.g.
  "cellranger count, 1 sample ~30k cells: 16 cpu, 64G, 2h10m (seff 71% mem)".
- Only `scancel` a job you submitted, and only after you've confirmed the job ID.
