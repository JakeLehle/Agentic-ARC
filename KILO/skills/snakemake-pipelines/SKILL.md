---
name: snakemake-pipelines
description: How the user's bioinformatics pipelines are built (click CLI with create-config/run-config wrapping a Snakemake workflow with per-rule conda envs and Python scripts) and how to read, extend or modify them correctly. Use when adding or changing a rule, script, config option or CLI command, wiring one pipeline's output into another (e.g. SRAscraper -> ClusterCatcher), or dealing with Snakemake versions.
---

# Snakemake pipelines (house layout)

## Layout every project follows

```
<Project>/
├── cli/cli.py              click group: entry point `<Project>` (setup.py/pyproject console_scripts)
├── cli/create_config.py    writes config.yaml from CLI args + optionals.yaml defaults
├── cli/run_config.py       loads config, finds the Snakefile, invokes snakemake
├── snakemake_wrapper/
│   ├── Snakefile           config parsing at top, rule all, rules, onsuccess/onerror
│   ├── rules/*.smk         optional modules (include:)
│   ├── envs/*.yaml         one conda env per rule group
│   ├── scripts/*.py        rule logic via `script:` directive
│   └── config.yaml         documented template
├── environment.yml         top-level env (runs the CLI + snakemake)
└── setup.py / pyproject    package data must list Snakefile, scripts/*.py, envs/*.yaml, rules/*.smk
```

User flow: `<Project> create-config ... config.yaml` -> `<Project> run-config config.yaml [--dry-run]`.

## Conventions to keep

- **Config-driven**: scripts read `snakemake.params` / config. No hardcoded paths or thresholds.
  A new option goes in **all** of: the CLI flag, `create_config`, the template `config.yaml`, the rule
  `params:`, the script, and the README config reference.
- **Scripts run both ways**: under Snakemake and standalone.
  ```python
  if __name__ == "__main__":
      try:
          snakemake            # injected by the script: directive
          run_from_snakemake()
      except NameError:
          main()               # argparse standalone entry
  ```
- **Logging**: write to `snakemake.log[0]` (a `logging.FileHandler`). A `log:` directive alone captures
  nothing for `script:` rules. Use tagged messages: `[STEP] ...`, `WARNING: ...`.
- `matplotlib.use("Agg")` before pyplot (headless nodes).
- **Resilience pattern** (ClusterCatcher): per-sample rules emit a small status JSON, and a
  `checkpoint` validates outputs on disk (size thresholds) and writes the validated sample list.
  Downstream rules use input functions that read it, so one bad sample never blocks the run.
- Every rule gets `log:`, and heavy rules get `threads:` plus `resources: mem_mb=..., runtime=...`
  (cluster submission needs them).
- `onsuccess` / `onerror` print where outputs and logs are.

## Snakemake version (check first: `snakemake --version`)

| Feature | v7 | v8+ |
|---|---|---|
| Python API | `snakemake.snakemake(snakefile=..., ...)` | removed: use the `snakemake` CLI via `subprocess`, or `snakemake.api` |
| Cluster submission | `--cluster "sbatch ..."` | removed: `--executor slurm` (plugin `snakemake-executor-plugin-slurm`) or a profile |
| Resources | `mem_mb`, `runtime` | same, plus `slurm_partition`, `slurm_account` |

An unpinned `snakemake` in setup.py or the env installs the latest version and breaks v7-only code.
Either pin `snakemake<8` or port the code. Ask the user which.

## Pipeline hand-off contracts

SRAscraper writes `{out}/metadata/dictionary_file.pkl` (`{GSE: DataFrame with run_accession, ...}`)
and `{out}/fastq/{GSE}/{SRR}/`. ClusterCatcher reads that pickle and auto-derives `fastq_base_dir`.
If you change columns, keys or the directory layout on either side, update the other side and both
READMEs, and test with a real pickle.

## Diagrams

For a pipeline diagram, describe the rules and edges from `snakemake --rulegraph` (DOT format)
to `diagram-design` if it is installed. Keep the DOT file next to the diagram.

## Before you say a change is done

`python -m py_compile` on the changed scripts, `snakemake --lint`, and a dry run with a real
config (`-n`). Then follow the `test-pipeline` skill.
