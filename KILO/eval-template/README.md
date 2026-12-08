# Agent evaluation tasks

Repeatable tasks for the coding agents, run by Agentic-ARC's `SCRIPTS/eval_agents.sh`.
Every change to the agent setup (a skill, a model, a backend, a prompt) is judged by
re-running these and comparing labels.

```bash
~/Agentic-ARC/SCRIPTS/eval_agents.sh --repo . --label baseline          # interactive session
sbatch -p gpu2v100 ~/Agentic-ARC/SCRIPTS/eval_job.sbatch --repo "$PWD" --label baseline
~/Agentic-ARC/SCRIPTS/eval_agents.sh --summary .                        # compare labels
```

- `tasks/*.md`: one task each: a `key: value` header (`agent`, `timeout`, `setup`, `check`),
  then the prompt.
- `results/<label>.tsv`: one row per task run (commit these; they are small).
- `runs/<label>/`: full JSON logs, diffs and check output (git-ignored).

Each task runs in a fresh worktree of HEAD, so commit before running.
