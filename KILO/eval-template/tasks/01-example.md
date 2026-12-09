---
agent: code
timeout: 1800
check: pytest -q
---
Replace this file with a real task from the project's backlog.

Good eval tasks are small, real and checkable:
- one clear goal the agent can finish in under 30 minutes;
- a `check:` command that passes only when the goal is met (a test, a grep, a dry run);
- optional `setup:` patch (relative to the repo) that plants a bug for the agent to find.

Write the prompt the way you would type it on your phone.
