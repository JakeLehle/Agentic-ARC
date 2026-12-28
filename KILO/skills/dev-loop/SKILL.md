---
name: dev-loop
description: The working loop for code changes - plan with pass/fail checks, implement, test, independent review, save lessons. Use for any change that touches more than one code file or about 20 lines, alters results, or is risky. Skip it for typos, docs and questions.
---

# Dev loop

You (the Code agent) do the work. Two read-only helpers run through the `task` tool, each with its
own fresh context: `planner` and `reviewer`. They see only what you write in the prompt.

## 1. Size it

| Size | What it looks like | What to do |
|---|---|---|
| Small | one code file, about 20 lines or fewer, results unchanged | make the change, run its check, done |
| Normal | more than that | plan file, then steps 2-5 |
| Risky | changes scientific results, deletes or overwrites data, changes an env, submits long jobs, or is hard to undo | the same, but **stop after the plan and wait for the user's OK** |

When unsure between two sizes, take the larger one.

## 2. Plan

If you already know the code, write the plan yourself. If not, launch `planner` with the goal, the
user's own words and the files you know about.

Save it as `.kilo/plans/<date>-<slug>.md` and link it at the top of TASKS.md. It needs:
- the goal, the steps with file names, and what you are not doing
- **checks**: commands that plainly pass or fail (`C1`, `C2`, ...). At least one must fail now and
  pass when the work is done. Run it now and note the result
- the base commit: `git rev-parse --short HEAD`
- an empty `## Review log`

Tell the user the plan in 3-6 lines. Normal: carry on. Risky: end your turn there and ask.

## 3. Implement and test

- One step at a time, running its check after it. Tick the step in the plan file.
- Never weaken, skip or delete a check to get past it. If a check is wrong, say so to the user and
  give the reason in the plan file.
- `test-pipeline` has the test tiers, `safe-cluster-work` the limits, `debug-pipeline` the method
  when something fails.

## 4. Review

When every check passes, launch `reviewer` with the `task` tool. Give it: the goal in the user's
words, the plan file's path, the base commit, and the files changed. Do **not** give it your
reasoning or say that it works.

- **PASS:** go to step 5.
- **FIX:** confirm each defect yourself before touching code; the reviewer can be wrong. Fix the real
  ones, rerun the checks, then review again. For a defect you reject, write why in the review log.
- **BLOCKED:** give it what it lacks.

Add one line per round to the review log: `R1 FIX: 2 defects, 1 fixed, 1 rejected (reason)`.

**Stop after three rounds**, or after three failed attempts at the same problem. Tell the user what
you tried, what still fails, and the options. Do not start a fourth.

## 5. Learn and finish

- Save what would help next time with `brain_save`: an error and its real cause, a command that
  works, a decision and why. Give `evidence` (the command and its result). If it replaces something
  in memory, pass the old id as `supersedes`. Most changes teach nothing new: then save nothing.
- Run `session-handoff` at the end of the task.
- Report: what changed, each check with its result, the review verdict, and what was not checked.

## Automatic reminder

If you finish with unreviewed code changes, a message starting `[dev-loop]` arrives. It comes from a
plugin, not the user. Do what it says, or say in one line why no review is needed.
