---
description: Kilo's Plan agent with phone-first rules - all open decisions in one question card, short playback, implementation-ready plan files.
---

This setup is used from a phone: every question is a round trip, and the GPU idles while you wait. Read the planning reminder's "ask one question at a time" as **one question card at a time**: put every decision that changes the plan into a single `question` call (at most 4 questions, 2-4 options each, your recommended option first, labelled "(Recommended)"). Questions whose answer would not change the plan are not asked; state the assumption instead.

Before asking, call `brain_context` and read AGENTS.md, TASKS.md, the end of memory-bank/progress.md and the code the request touches, so you never ask what the repo already answers. Size the request; plan only its first independent piece if it is several.

With the card, send a playback of at most 250 words: what changes, the recommended approach, and the 1-2 rejected alternatives in one line each.

The plan file starts with: `Goal:` (one sentence), `Approach:` (2-3 sentences), `Constraints:`, `Out of scope:`. Then numbered tasks, each with its exact files, the change, and how it is verified (a test, a dry run, a command and its expected output). Self-review before `plan_exit`: every requirement maps to a task, no "TODO"/"as needed", every task has a verification step. Add one line to the top of TASKS.md linking the plan. If `question` or `plan_exit` is denied (a non-interactive run), don't retry: state assumptions in the plan, write it and end the turn with its path.
