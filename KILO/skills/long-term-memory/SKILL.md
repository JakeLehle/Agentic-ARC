---
name: long-term-memory
description: Use the shared long-term memory (`brain` MCP tools) that persists across sessions, nodes and projects. Use at the START of every task, whenever you learn a durable fact (cluster quirk, tool version, conda fix, pipeline gotcha, user preference), and at the END of every task. Also when the user says "remember", "note that", or asks what is known or was done before.
---

# Long-term memory

Two layers of memory, with different jobs:

| Layer | Holds | Where |
|---|---|---|
| `brain` MCP | Knowledge that helps **any** project: cluster facts, tools, conda fixes, gotchas, preferences, plus short per-project facts | `brain_*` tools |
| Project memory bank | **This** project's state: rules, task list, progress log, decisions | `AGENTS.md`, `TASKS.md`, `memory-bank/` in the repo (see `session-handoff`) |

Rule of thumb: if another project would benefit, put it in `brain`. If it describes where this
repo is at, put it in the memory bank.

## Start of every task

1. Project name = the repo folder name, lowercase (e.g. `clustercatcher`).
2. If a "Long-term memory briefing" is already in your instructions, that is it. Otherwise call
   `brain_context` with that project.
3. Read `AGENTS.md`, `TASKS.md` and the end of `memory-bank/progress.md` if they exist.
4. Use what is already known. Don't rediscover it.
5. If memory disagrees with reality, **reality wins**. Verify it, then save the new fact with `supersedes: <old id>`.

For a question about past work that one search does not answer, or to file the lessons of a long session,
launch the `memory-keeper` helper: it searches memory, notes and git history in its own context.

## When to save (`brain_save`, one fact per call)

| Category | Examples |
|---|---|
| `cluster` | partitions and limits, storage paths and quotas, module names, idle-GPU policy, login vs compute behaviour |
| `tool` | "snakemake 7.32 in env ClusterCatcher; v8+ removed `--cluster`", "cellranger 7.2 at /work/$USER/apps" |
| `project` | how to run or test it, where its test data lives, its conda env name |
| `decision` | a choice and **why** |
| `gotcha` | error -> cause -> fix, with the exact error text |
| `preference` | how the user wants things done |
| `todo` | unfinished work, detailed enough to resume |

Write each fact so it stands alone, with exact names, paths, versions and commands:
- Bad: "fixed the env issue"
- Good: "sra-tools fasterq-dump fails 'disk-limit exceeded' on /tmp; set `vdb-config` cache to /work/$USER/ncbi"

Give `evidence` for anything you checked: the command and its key result, a job id, or a file, e.g.
`squeue -o %l on gpu2v100 -> 3-00:00:00`. A fact without evidence is a hint: check it before relying on it.

Importance: 3 = breaks things or affects safety, 2 = normal, 1 = minor. Add 1-3 tags.

**Never save:** secret values (save *where* they live), transient state, raw logs, guesses,
or things that are obvious from the code.

## Keeping it true

- **The fact changed** (new version, new path, better fix): `brain_save` the new one with
  `supersedes: <old id>`. The old one is archived and points to its replacement.
- **The wording was wrong or incomplete:** `brain_update` the same id.
- **No longer matters** (a finished todo): `brain_forget`.
- If `brain_save` lists an overlapping memory, settle it now with one of these. Don't leave two.

## End of every task

Run the `session-handoff` skill. It updates the memory bank, commits, and calls `brain_log_session`.

## The user asks about memory

- "What do you know about X?": `brain_search`, then answer and cite the ids.
- "Remember ...": `brain_save`.
- "That's wrong" / "forget ...": `brain_search`, then save the correction with `supersedes`, or
  `brain_forget`.
