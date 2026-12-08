#!/usr/bin/env python3
"""
context_budget.py - what the agent setup costs in context before any work starts

Kilo puts every installed skill's description in the system prompt, plus the
global and project AGENTS.md and the tool definitions of MCP servers. On local
models with 64K-128K contexts that standing cost matters, so every addition to
the kit should show up here.

  context_budget.py [--skills DIR] [--config DIR] [--project DIR] [--short]

Token counts are estimates (about 4 characters a token for English and code);
compare them between setups rather than reading them as exact.
Standard library only (Python 3.6+).
"""

import argparse
import glob
import json
import os
import re
import subprocess
import sys


def tokens(chars):
    return (chars + 3) // 4


def frontmatter(path):
    try:
        text = open(path, encoding="utf-8", errors="replace").read()
    except OSError:
        return "", "", 0
    m = re.match(r"^---\n(.*?)\n---\n?(.*)$", text, re.S)
    if not m:
        return "", "", len(text)
    head, body = m.group(1), m.group(2)
    name = re.search(r"^name:\s*(.+)$", head, re.M)
    desc = re.search(r"^description:\s*(.*)$", head, re.M)
    d = desc.group(1).strip() if desc else ""
    if d in (">", "|", ">-", "|-", ""):          # block scalar: indented lines follow
        lines, grab = [], False
        for line in head.splitlines():
            if line.startswith("description:"):
                grab = True
                continue
            if grab:
                if line.startswith((" ", "\t")):
                    lines.append(line.strip())
                else:
                    break
        d = " ".join(lines)
    return (name.group(1).strip().strip("\"'") if name else os.path.basename(os.path.dirname(path))), d, len(body)


def brain_tools_chars():
    """Size of the brain MCP server's tool list, as Kilo receives it."""
    server = os.path.expanduser("~/.kilo/mcp/brain/brain_server.py")
    if not os.path.exists(server):
        return 0
    msgs = (
        '{"jsonrpc":"2.0","id":1,"method":"initialize","params":{"protocolVersion":"2025-06-18","capabilities":{},"clientInfo":{"name":"budget","version":"0"}}}\n'
        '{"jsonrpc":"2.0","id":2,"method":"tools/list"}\n'
    )
    try:
        out = subprocess.run([sys.executable, server], input=msgs.encode(), stdout=subprocess.PIPE,
                             stderr=subprocess.DEVNULL, timeout=20).stdout.decode()
    except Exception:
        return 0
    for line in out.splitlines():
        try:
            msg = json.loads(line)
        except ValueError:
            continue
        if msg.get("id") == 2:
            res = msg.get("result", {})
            return len(json.dumps(res.get("tools", []))) + len(json.dumps(res.get("instructions", "")))
    return 0


def main():
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    home = os.path.expanduser("~")
    ap.add_argument("--skills", default=os.environ.get("KILO_SKILLS_DIR", os.path.join(home, ".kilo", "skills")))
    ap.add_argument("--config", default=os.environ.get("KILO_CONFIG_DIR", os.path.join(home, ".config", "kilo")))
    ap.add_argument("--project", default=os.getcwd())
    ap.add_argument("--short", action="store_true", help="one line, for start_ai_session.sh")
    a = ap.parse_args()

    skills = []
    for path in sorted(glob.glob(os.path.join(a.skills, "*", "SKILL.md"))):
        name, desc, body = frontmatter(path)
        skills.append((name, len(name) + len(desc) + 10, body))
    listing = sum(s[1] for s in skills)
    g_agents = os.path.join(a.config, "AGENTS.md")
    p_agents = os.path.join(a.project, "AGENTS.md")
    g = os.path.getsize(g_agents) if os.path.exists(g_agents) else 0
    p = os.path.getsize(p_agents) if os.path.exists(p_agents) and os.path.abspath(p_agents) != os.path.abspath(g_agents) else 0
    brain = brain_tools_chars()
    standing = tokens(listing) + tokens(g) + tokens(p) + tokens(brain)

    if a.short:
        print("~%d tokens before any work: %d skills listed ~%d, AGENTS.md ~%d, brain tools ~%d"
              % (standing, len(skills), tokens(listing), tokens(g) + tokens(p), tokens(brain)))
        return 0

    print("Standing context (every session, before any work)")
    print("  %-34s %8s" % ("skill descriptions (%d skills)" % len(skills), "~%d" % tokens(listing)))
    print("  %-34s %8s" % ("global AGENTS.md", "~%d" % tokens(g)))
    print("  %-34s %8s" % ("project AGENTS.md (%s)" % os.path.basename(os.path.abspath(a.project)), "~%d" % tokens(p)))
    print("  %-34s %8s" % ("brain MCP tools", "~%d" % tokens(brain)))
    print("  %-34s %8s   tokens (estimate)" % ("total", "~%d" % standing))
    print("  plus Kilo's own system prompt and built-in tools, and any other MCP servers / plugins")
    print()
    print("Loaded only when used (largest first)")
    for name, _, body in sorted(skills, key=lambda s: -s[2])[:30]:
        print("  %-34s %8s" % (name, "~%d" % tokens(body)))
    return 0


if __name__ == "__main__":
    sys.exit(main())
