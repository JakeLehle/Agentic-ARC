---
name: hpc-environment
description: Read-only survey of the HPC session you are running in (SLURM job, walltime, partition, GPUs, CPUs/memory allotted, storage and quotas, modules, conda installs and envs, snakemake version, git/SSH setup) that records durable facts in brain. Use on first work in a session with no cluster facts in memory, before submitting jobs or creating envs, or when asked "what resources do I have" / "where should this run".
---

# HPC environment check

You run **inside the user's SLURM allocation** on a compute node (Arc, UTSA), driven by a local
model. There is no sudo and no Docker. Software comes from conda envs and `module load`.
Storage is shared between nodes.

## 1. Memory first

`brain_context` (no project). If cluster facts are already stored, only check what can change
per session: job, walltime, GPUs, free quota.

## 2. Run the survey (read-only, ~10 s)

```bash
bash ~/.kilo/skills/hpc-environment/scripts/hpc_recon.sh
```

It reports the job, walltime, GPUs, CPUs and memory you were allotted, filesystems and quotas,
modules, conda base and envs, channel config, snakemake/sra-tools/cellranger versions, and pitfalls
such as `~/.local` pip packages or a nearly full quota.

Facts per **partition** (node RAM, GPU memory, local disk, `/work` read speed, CUDA modules)
come from a short batch job, not this session:
`sbatch -p <partition> ~/Agentic-ARC/SCRIPTS/survey_partition.sbatch`
(the report lands in `~/.agentic-arc/survey/`).

## 3. Key facts to keep in mind

- **Walltime**: the session dies when it ends. Check it with `squeue -h -j $SLURM_JOB_ID -o %L`
  and run `session-handoff` one hour before the end.
- **Idle-GPU policy**: Arc kills GPU jobs after ~2 h of GPU inactivity. Your own model inference is
  the GPU load. Don't wait idle on long commands; send long work to `sbatch` (`slurm-jobs` skill).
  **Never** generate synthetic GPU load.
- **This node is for the agent.** The GPUs here serve your LLM. Heavy CPU/RAM pipeline steps
  (Cell Ranger, popV, Kraken2) belong in batch jobs on CPU partitions, not in this session.
- **Storage**: `$HOME` and `/work/$USER` are shared by every node. `/tmp` is node-local, small,
  and wiped after the job. Never use `/tmp` for outputs or caches that must survive.
- **The `agentic-arc` env runs Kilo, Node and Ollama.** Never install into it or change it.

## 4. Save to brain (cluster-wide, no project)

One fact per `brain_save`. Only save facts that aren't stored yet or have changed:
- `cluster`: partitions you can use and their limits, storage paths and quota sizes, the filesystem
  type of `/work` and `$HOME`, `/tmp` size, how modules work here.
- `tool`: conda location and frontend (mamba?), channel priority, snakemake version per env,
  where Cell Ranger and reference data live.
- `gotcha` (importance 3): pip packages in `~/.local` (they leak into every env), quota above 85%,
  a `.condarc` with `defaults` mixed with `conda-forge`.

## 5. Report

Give a short table: job and walltime left, GPUs, CPUs/memory, quota headroom, envs found,
and any warnings.
