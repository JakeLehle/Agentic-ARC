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
2. Call `brain_context` with that project.
3. Read `AGENTS.md`, `TASKS.md` and the end of `memory-bank/progress.md` if they exist.
4. Use what is already known. Don't rediscover it.
5. If memory disagrees with reality, **reality wins**. Verify it, then `brain_update` or `brain_forget`.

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

Importance: 3 = breaks things or affects safety, 2 = normal, 1 = minor. Add 1-3 tags.

**Never save:** secret values (save *where* they live), transient state, raw logs, guesses,
or things that are obvious from the code.

If `brain_save` lists an overlapping memory, update that one instead of adding a duplicate.

## End of every task

Run the `session-handoff` skill. It updates the memory bank, commits, and calls `brain_log_session`.

## The user asks about memory

- "What do you know about X?": `brain_search`, then answer and cite the ids.
- "Remember ...": `brain_save`.
- "That's wrong" / "forget ...": `brain_search`, then `brain_update` or `brain_forget`.
