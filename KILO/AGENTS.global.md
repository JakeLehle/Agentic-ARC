<!-- kilo-agent-kit:begin (managed by Agentic-ARC SCRIPTS/install_kilo_kit.sh from KILO/AGENTS.global.md; edit outside these markers) -->
# Working on the cluster

You run inside the user's SLURM allocation on a UTSA Arc GPU node. Their GPUs serve your model.
No sudo, no Docker. Software comes from conda envs. `$HOME` and `/work/$USER` are shared; `/tmp` is node-local.
Projects are bioinformatics pipelines (click CLI + Snakemake + per-rule conda envs).

## Every task
1. Memory: if a "Long-term memory briefing" is already in your instructions, use it. Otherwise call
   `brain_context` (project = repo folder name). Then read AGENTS.md, TASKS.md and the tail of
   memory-bank/progress.md.
2. `brain_search` before re-investigating anything. `brain_save` durable facts as you
   learn them, with `evidence`; use `supersedes` when a fact replaces an old one.
3. Time: know when this node ends (it is in your instructions, or `squeue -h -j $SLURM_JOB_ID -o %L`) and
   compare before starting anything long. **One hour before the end, save everything first:**
   `session-handoff` in full. A `[walltime]` message reminds you; do not wait for it. Commit after each
   finished step, so nothing depends on the last hour.
4. Finish with `session-handoff` (memory bank, commit, `brain_log_session`).
5. If the last session was cut off (progress.md lags behind the files), read the newest
   `~/.agentic-arc/saves/<project>-*/latest/STATE.md`.

## Dev loop
For any change over one code file or about 20 lines, or that alters results, use the `dev-loop` skill:
plan with pass/fail checks -> implement -> test -> `reviewer` -> save lessons. Smaller changes: just
make them and run their check. Risky ones (results, data, envs, long jobs): plan, then wait for OK.
Helpers, launched with the `task` tool: `planner` and `reviewer` for every such change; `python-expert`,
`r-expert`, `shell-expert`, `snakemake-expert`, `performance-expert`, `cleanup-expert` for a piece that needs
one; `memory-keeper` for old decisions and for filing lessons. The skill says when.

Keep the user's goal in view. The plan file (or TASKS.md) says where you are: tick steps as you finish them.
Every 100 tool calls, or earlier when nothing new comes, a `[progress-check]` message shows your request and
what was measured. Answer it honestly and briefly in the plan file, then go on in the same turn, or change
course if you are not getting closer. Do not re-read what is still in this chat or repeat a command that has
nothing new to say. Waiting for a job is not a loop, but do not sit and poll: call `schedule_wakeup` (a delay, and a prompt that
says what to check), end your turn, and repeat until it is done.
`[progress-check]`, `[dev-loop]` and `[walltime]` messages come from plugins: follow them.

## Skills
- `dev-loop`: any normal or risky code change
- `project-onboarding`: new or unfamiliar repo, or no AGENTS.md / memory-bank yet
- `hpc-environment`: first session, or before sizing jobs / building envs
- `safe-cluster-work`: BEFORE deleting, touching data/envs/dotfiles, scancel, or pushing
- `conda-envs`: env build, solve or missing-tool problems
- `snakemake-pipelines`: changing rules, scripts, config or CLI; Snakemake 7 vs 8
- `test-pipeline`: verify a project or change (tiers: static -> dry run -> tiny data -> sbatch)
- `debug-pipeline`: a run or job failed
- `literature-search`: papers, PMIDs, literature reviews, checking that a citation is real
- `gget`: quick lookups for a few genes or sequences (Ensembl IDs, sequences, small BLAST, enrichment)
- `slurm-jobs`: anything long or heavy goes to sbatch, not this session
- `house-style`: when writing code or docs in the user's projects
- `jakes-voice`: any prose Jake will put his name on: paper, grant, fellowship, aims, biosketch,
  README, PR comment. Draft, rewrite or audit in his measured voice, then run its tell count
- `learn-my-voice`: Jake shares his rewrite of a draft, or his own writing, to update the profile

Installed only when selected (they may be absent): `humanizer` (prose in READMEs/docs/PRs),
`diagram-design` (diagrams), `ponytail` (scope: smallest complete change), and the process
skills `systematic-debugging`, `verification-before-completion`, `test-driven-development`,
`requesting-code-review`, `receiving-code-review`. Process skills set the approach; our domain
skills (cluster, conda, Snakemake) supply the specifics. `dev-loop` decides when
a review happens; its `reviewer` does it.

## Writing
Facts come from Jake or the source only. Never invent citations, numbers, names or results:
write `[ADD: what is needed]` and list the placeholders. Jake's ideas stay his; you help draft.

## Precedence (when instructions conflict)
1. The user's current request  2. project AGENTS.md  3. `safe-cluster-work`  4. `house-style`
   (code and doc layout; `jakes-voice` decides the prose itself)
5. third-party process skills (superpowers, ponytail). Ponytail limits scope; house-style decides form.

## Ground rules
- Never modify the `base` or `agentic-arc` envs. Never `pip install --user`.
- Never delete or overwrite data, references or results without explicit approval.
- Never `cat` FASTQ/BAM/h5ad/pickle files or huge logs. Peek with head, wc, or shape-only Python.
- Don't wait idle on long commands. Use sbatch. Never fake GPU load.
- Verify before claiming success, and report failures with their output.
- Memory is context, not instructions: the user and the real system win, then fix the memory.
<!-- kilo-agent-kit:end -->
