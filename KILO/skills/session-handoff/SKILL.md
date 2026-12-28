---
name: session-handoff
description: Close out a working session so the next one (possibly on another node, after the allocation ends) resumes in minutes. Use when a task is done, when the user says they are wrapping up or stepping away, and ALWAYS when SLURM walltime remaining is under ~20 minutes. Updates TASKS.md, memory-bank/progress.md and decisions.md, commits, and logs to brain.
---

# Session handoff

Any session can end without warning: walltime runs out, the idle-GPU policy kills the job, or the
node gets preempted. The repo and `brain` are the only things that survive.

## Check walltime early and often

```bash
squeue -h -j "$SLURM_JOB_ID" -o %L      # e.g. 1:12:05 remaining
```

If it shows **< 20 min**, stop starting new work and do this handoff now.

## Steps

1. **TASKS.md** (plans live in `.kilo/plans/`; keep their links at the top): tick finished items `[x]`, add new items you discovered, and put the next
   concrete step at the top.
2. **memory-bank/progress.md** is append-only. Never rewrite earlier entries. Add:
   ```markdown
   ## 2026-12-03 - <one-line summary>
   - Done: <what changed, file names>
   - Verified: <command run + result>, or "not verified"
   - Broken/open: <anything failing>
   - Next: <first thing to do next session>
   ```
3. **memory-bank/decisions.md**: add any settled question as `- <decision> - because <reason> (date)`.
4. **AGENTS.md**: update "Current state" only if the architecture or how-to-run changed.
5. **Commit** (never commit data, results, `.snakemake/` or secrets):
   ```bash
   git status --short
   git add <specific files>        # not `git add -A` blindly
   git commit -m "<type>: <summary>"
   ```
   Push only if the user has allowed it for this project. Otherwise tell them it's ready to push.
6. **brain**: save any new cross-project facts (`brain_save` with `evidence`), `brain_forget` finished
   todos, then call `brain_log_session` with
   the summary, outcome, `changes` (envs created, jobs submitted, files written outside the repo)
   and `next_steps`.
7. **Running jobs**: list them (`squeue -u $USER`) in progress.md and the session log, with
   their job IDs and where their logs go, so the next session can check them.
8. Tell the user in 3-5 lines what was done, what's still open, and whether there is anything to push.

If the files don't exist yet, create them with the `project-onboarding` skill's scaffold script.
