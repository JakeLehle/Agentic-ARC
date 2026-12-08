#!/usr/bin/env python3
"""
eval_parse.py - numbers from `kilo run --format json` logs, and result summaries

Used by eval_agents.sh. Standard library only (Python 3.6+).

  eval_parse.py run <log.jsonl>
      One run's metrics, as tab-separated key=value pairs on one line:
        steps        model turns (step_finish events)
        tok_in       input tokens summed over steps (what the run cost to read)
        tok_out      output tokens summed over steps (reasoning included)
        peak_ctx     largest single-step context (input + cache reads): how close
                     the run came to the model's context limit
        tools        tool calls
        skills       skills loaded through the skill tool, comma-separated
        errors       error events

  eval_parse.py summary <results.tsv> [<results.tsv> ...]
      Compare labels: pass rate, median wall time, tokens, per-task outcome.

Event shapes (Kilo CLI, Dec 2026): every line is {"type": ..., "part": {...}};
step_finish parts carry tokens {input, output, reasoning, cache{read, write}};
tool_use parts carry tool and state.input. Unknown or malformed lines are
skipped rather than failing the run, so a Kilo upgrade degrades the numbers
instead of breaking the harness.
"""

import csv
import json
import statistics
import sys


def _num(value):
    try:
        return int(value or 0)
    except (TypeError, ValueError):
        return 0


def parse_run(path):
    m = {"steps": 0, "tok_in": 0, "tok_out": 0, "peak_ctx": 0, "tools": 0, "errors": 0}
    skills = []
    with open(path, encoding="utf-8", errors="replace") as fh:
        for line in fh:
            line = line.strip()
            if not line.startswith("{"):
                continue
            try:
                ev = json.loads(line)
            except ValueError:
                continue
            kind = ev.get("type")
            part = ev.get("part") or {}
            if kind == "step_finish":
                tok = part.get("tokens") or {}
                cache = tok.get("cache") or {}
                tin = _num(tok.get("input"))
                m["steps"] += 1
                m["tok_in"] += tin
                m["tok_out"] += _num(tok.get("output")) + _num(tok.get("reasoning"))
                m["peak_ctx"] = max(m["peak_ctx"], tin + _num(cache.get("read")))
            elif kind == "tool_use":
                m["tools"] += 1
                if part.get("tool") == "skill":
                    state = part.get("state") or {}
                    name = (state.get("input") or {}).get("name")
                    if name and name not in skills:
                        skills.append(name)
            elif kind == "error":
                m["errors"] += 1
    m["skills"] = ",".join(skills) or "-"
    return m


def summary(paths):
    rows = []
    for p in paths:
        with open(p, encoding="utf-8") as fh:
            rows.extend(csv.DictReader(fh, delimiter="\t"))
    if not rows:
        print("no results")
        return
    labels = []
    for r in rows:
        if r["label"] not in labels:
            labels.append(r["label"])
    print("%-28s %5s %6s %9s %10s %9s %s" % ("label", "runs", "pass", "wall(med)", "tok_in", "tok_out", "model / backend"))
    for lab in labels:
        rs = [r for r in rows if r["label"] == lab]
        checked = [r for r in rs if r["check"] in ("pass", "fail")]
        passed = sum(1 for r in checked if r["check"] == "pass")
        walls = [float(r["wall_s"]) for r in rs if r["wall_s"]]
        print("%-28s %5d %6s %9s %10d %9d %s / %s" % (
            lab[:28], len(rs), "%d/%d" % (passed, len(checked)),
            "%.0fs" % statistics.median(walls) if walls else "-",
            sum(_num(r["tok_in"]) for r in rs), sum(_num(r["tok_out"]) for r in rs),
            rs[-1]["model"], rs[-1]["backend"]))
    tasks = []
    for r in rows:
        if r["task"] not in tasks:
            tasks.append(r["task"])
    print()
    print("%-30s " % "task" + " ".join("%-14s" % lab[:14] for lab in labels))
    for t in tasks:
        cells = []
        for lab in labels:
            hit = [r for r in rows if r["label"] == lab and r["task"] == t]
            if not hit:
                cells.append("-")
                continue
            r = hit[-1]
            cell = "%s %ss" % (r["check"], r["wall_s"].split(".")[0] if r["wall_s"] else "?")
            if r["exit"] not in ("0", ""):
                cell += " x%s" % r["exit"]
            cells.append(cell)
        print("%-30s " % t[:30] + " ".join("%-14s" % c[:14] for c in cells))


def main(argv):
    if len(argv) >= 3 and argv[1] == "run":
        m = parse_run(argv[2])
        print("\t".join("%s=%s" % (k, m[k]) for k in ("steps", "tok_in", "tok_out", "peak_ctx", "tools", "skills", "errors")))
        return 0
    if len(argv) >= 3 and argv[1] == "summary":
        summary(argv[2:])
        return 0
    print(__doc__)
    return 2


if __name__ == "__main__":
    sys.exit(main(sys.argv))
