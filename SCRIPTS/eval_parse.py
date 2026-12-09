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

  eval_parse.py values <log.jsonl>
      The same metrics as bare tab-separated values in that order, for the shell
      to read without sed (whose handling of \t differs between versions).

  eval_parse.py timeline <log.jsonl>
      Step by step: each tool call (name, status, the gist of its input, any
      error) and each step's tokens. For runs that time out or go astray.

  eval_parse.py diffstat <run.diff>
      files_changed, lines_added, lines_removed of a saved diff, tab-separated.

  eval_parse.py repair <results.tsv> <runs dir>
      Recompute the metric columns of every row from the saved logs and diffs
      (keeps a .bak copy). For results written before the column fix.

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


METRICS = ("steps", "tok_in", "tok_out", "peak_ctx", "tools", "skills", "errors")
COLUMNS = ("date label task agent model backend kilo head exit check wall_s steps tok_in tok_out "
           "peak_ctx tools skills errors files_changed lines_added lines_removed").split()


def _gist(value, width=110):
    if isinstance(value, dict):
        for key in ("filePath", "path", "command", "pattern", "name", "description", "questions"):
            if key in value:
                value = "%s=%s" % (key, value[key])
                break
    text = " ".join(str(value).split())
    return text if len(text) <= width else text[:width - 3] + "..."


def timeline(path):
    t0 = None
    step = 0
    with open(path, encoding="utf-8", errors="replace") as fh:
        for line in fh:
            try:
                ev = json.loads(line)
            except ValueError:
                continue
            ts = ev.get("timestamp")
            if t0 is None and ts:
                t0 = ts
            at = "%6.0fs" % ((ts - t0) / 1000.0) if ts and t0 else "      "
            kind = ev.get("type")
            part = ev.get("part") or {}
            if kind == "step_finish":
                step += 1
                tok = part.get("tokens") or {}
                print("%s  step %-3d in %-7s out %-6s reasoning %s" % (
                    at, step, tok.get("input"), tok.get("output"), tok.get("reasoning")))
            elif kind == "tool_use":
                st = part.get("state") or {}
                err = st.get("error")
                print("%s    %-12s %-9s %s%s" % (at, part.get("tool"), st.get("status"), _gist(st.get("input")),
                                                ("  ERROR: " + _gist(err, 160)) if err else ""))
            elif kind == "text":
                print("%s    text: %s" % (at, _gist(part.get("text"), 140)))
            elif kind == "error":
                print("%s    ERROR EVENT: %s" % (at, _gist(ev.get("error"), 200)))
    if step == 0:
        print("(no completed steps in %s)" % path)
    return 0


def diffstat(path):
    files = added = removed = 0
    try:
        with open(path, encoding="utf-8", errors="replace") as fh:
            for line in fh:
                if line.startswith("diff --git "):
                    files += 1
                elif line.startswith("+") and not line.startswith("+++ "):
                    added += 1
                elif line.startswith("-") and not line.startswith("--- "):
                    removed += 1
    except OSError:
        return None
    return files, added, removed


def repair(tsv, runs):
    import os
    import shutil
    lines = open(tsv, encoding="utf-8").read().splitlines()
    if not lines:
        return 1
    shutil.copy2(tsv, tsv + ".bak")
    out = ["\t".join(COLUMNS)]
    fixed = 0
    for line in lines[1:]:
        cells = line.split("\t")
        if len(cells) < 11:
            out.append(line)
            continue
        head = cells[:11]                      # date ... wall_s were never affected
        task = head[2]
        log = os.path.join(runs, task + ".jsonl")
        if not os.path.exists(log):
            out.append(line)
            continue
        m = parse_run(log)
        ds = diffstat(os.path.join(runs, task + ".diff")) or ("?", "?", "?")
        out.append("\t".join(head + [str(m[k]) for k in METRICS] + [str(x) for x in ds]))
        fixed += 1
    with open(tsv, "w", encoding="utf-8") as fh:
        fh.write("\n".join(out) + "\n")
    print("repaired %d row(s) in %s (backup: %s.bak)" % (fixed, tsv, tsv))
    return 0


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
    if len(argv) >= 3 and argv[1] == "values":
        m = parse_run(argv[2])
        print("\t".join(str(m[k]) for k in METRICS))
        return 0
    if len(argv) >= 3 and argv[1] == "timeline":
        return timeline(argv[2])
    if len(argv) >= 3 and argv[1] == "diffstat":
        print("\t".join(str(x) for x in (diffstat(argv[2]) or (0, 0, 0))))
        return 0
    if len(argv) >= 4 and argv[1] == "repair":
        return repair(argv[2], argv[3])
    if len(argv) >= 3 and argv[1] == "summary":
        summary(argv[2:])
        return 0
    print(__doc__)
    return 2


if __name__ == "__main__":
    sys.exit(main(sys.argv))
