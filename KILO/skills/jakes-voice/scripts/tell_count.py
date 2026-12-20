#!/usr/bin/env python3
"""Counting pass over a draft: Jake's seven tells, claim calibration, house style
and sentence rhythm. Reports counts and locations; never rewrites.

Usage:
  python3 tell_count.py DRAFT.md [--profile voice-profile.md] [--all] [--json]
  python3 tell_count.py DRAFT.docx --fingerprint        # stylometric fingerprint only
  cat draft.txt | python3 tell_count.py -

Severity: flag = fix unless there is a reason to keep it; check = read it and
decide; info = context only.
"""

from __future__ import annotations

import argparse
import json
import os
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import voicelib as vl  # noqa: E402

ORDER = ["1 over-determination", "2 antithetical reframe", "3 vague attribution", "4 tidy causal chain",
         "5 thematic over-unity", "6 lexical/punctuation", "7 sentence rhythm", "C claim calibration",
         "S house style", "H other humanizer tells"]


# Metrics where using fewer than Jake's baseline is never a problem.
HIGHER_ONLY = {"rather than", "not X but Y / not just", "semicolons", "colons", "em dashes", "suggest", "indicate",
               "show/reveal", "demonstrate", "confirm", "jake banned words", "contractions"}


def bar(n: int, scale: int) -> str:
    return "#" * max(1 if n else 0, round(n * 30 / scale)) if scale else ""


def render(path: str, r: dict, baseline: dict, show_all: bool, cap: int) -> str:
    sc, rh = r["scorecard"], r["rhythm"]
    out = [f"Tell count: {path}", f"{r['words']:,} words, {r['sentences']} sentences, {r['paragraphs']} paragraphs", ""]
    rows = [
        ("'rather than' per 3,000 words", sc["rather_than"]["per_3000"], f"<= {sc['rather_than']['target_max_per_3000']}", sc["rather_than"]["status"]),
        ("  raw count", sc["rather_than"]["count"], "", ""),
        ("All reframes flagged (rather than, not X but Y...)", sc["all_reframes"], "", ""),
        ("Dashes (em, or en used as a dash)", sc["dashes"]["count"], f"{sc['dashes']['target_max']}", sc["dashes"]["status"]),
        ("Jake's banned words and phrases", sc["jake_banned_words"]["count"], f"{sc['jake_banned_words']['target_max']}", sc["jake_banned_words"]["status"]),
        ("Vague attribution with no source in sentence", sc["vague_attribution_unsourced"]["count"], f"{sc['vague_attribution_unsourced']['target_max']}", sc["vague_attribution_unsourced"]["status"]),
    ]
    if "rhythm" in sc:
        x = sc["rhythm"]
        rows += [
            ("Sentence-length CV", x["cv"], f">= {x['cv_min']}", "ok" if x["cv"] >= x["cv_min"] else "FLAT"),
            ("Share of sentences within 3 words of median", x["share_within3"], f"<= {x['share_within3_max']}", "ok" if x["share_within3"] <= x["share_within3_max"] else "FLAT"),
            ("Longest run inside a 6-word length window", x["longest_flat_run"], f"<= {x['flat_run_max']}", "ok" if x["longest_flat_run"] <= x["flat_run_max"] else "FLAT"),
        ]
    else:
        rows.append(("Sentence rhythm", "-", "", "too few sentences to judge (need 12)"))
    rows += [
        ("Causal connectors / discontinuities per 1,000", f"{sc['causal_per_1000']} / {sc['discontinuity_per_1000']}", "", sc["tidy_chain_status"]),
        ("Triads per 1,000 words", sc["triads_per_1000"], "", ""),
        ("Numerals per 100 words", sc["numerals_per_100_words"], "", ""),
    ]
    out.append("SCORECARD")
    for name, val, tgt, st in rows:
        out.append(f"  {name:<52}{str(val):>10}  {tgt:<9}{st}")
    lad = sc["claim_ladder"]
    out.append("  Claim ladder: " + ", ".join(f"{k} {v}" for k, v in lad.items()))
    out.append("")

    if baseline:
        out.append("VERSUS JAKE'S BASELINE (per 1,000 words unless noted)")
        out += baseline_rows(r, baseline)
        out.append("")

    if rh.get("n", 0) >= 3:
        out.append("SENTENCE LENGTHS (words)")
        out.append(f"  mean {rh['mean']}, median {rh['median']}, sd {rh['sd']}, range {rh['min']}-{rh['max']}, "
                   f"p10 {rh['p10']}, p90 {rh['p90']}")
        scale = max(rh["histogram"].values()) or 1
        for k, v in rh["histogram"].items():
            out.append(f"  {k:>6} {v:>4} {bar(v, scale)}")
        out.append("")

    hits = r["hits"]
    by_cat: dict[str, list[dict]] = {}
    for h in hits:
        by_cat.setdefault(h["category"], []).append(h)
    if sc["tidy_chain_status"] == "TIDY":
        by_cat.setdefault("4 tidy causal chain", []).extend(r["causal_hits"])
    out.append("FINDINGS (flag = fix unless there is a reason; check = read and decide)")
    for cat in ORDER:
        if cat == "5 thematic over-unity":
            if r["thematic_unity_candidates"]:
                out.append(f"\n{cat.upper()}")
                for u in r["thematic_unity_candidates"]:
                    out.append(f"  '{u['word']}' closes {u['paragraph_closers']} of {u['of']} paragraphs: let one direction stand on its own")
            continue
        if cat == "7 sentence rhythm":
            continue
        items = by_cat.get(cat, [])
        items = [h for h in items if h["severity"] != "info" or cat == "4 tidy causal chain"]
        if not items:
            continue
        out.append(f"\n{cat.upper()} ({len(items)})")
        per_label: dict[str, int] = {}
        for h in items:
            per_label[h["label"]] = per_label.get(h["label"], 0) + 1
            if not show_all and per_label[h["label"]] > cap:
                continue
            out.append(f"  [p{h['para']} s{h['sent']}] {h['severity']:<5} {h['label']}: \"{h['match']}\"")
            out.append(f"      {h['context']}")
        hidden = {k: v - cap for k, v in per_label.items() if v > cap and not show_all}
        for k, v in hidden.items():
            out.append(f"  ... {v} more '{k}' (use --all)")
    if r["gene_like_tokens"]:
        out.append("\nMANUAL CHECK")
        out.append("  Italicize gene and mRNA names; protein names plain; A3A and A3B stay plain. Gene-like tokens found: "
                   + ", ".join(r["gene_like_tokens"][:30]))
    return "\n".join(out)


def baseline_rows(r: dict, baseline: dict) -> list[str]:
    fp = r.get("_fingerprint") or {}
    rows = []
    b_len = baseline.get("sentence_length", {})
    d_len = fp.get("sentence_length", {})
    for k in ("mean", "sd", "cv", "p10", "p90"):
        if k in b_len and k in d_len:
            rows.append(f"  {'sentence length ' + k:<40}{d_len[k]:>9}  baseline {b_len[k]}")
    b, d = baseline.get("per_1000_words", {}), fp.get("per_1000_words", {})
    enough = r.get("words", 0) >= 800  # per-1,000 rates are noise on short texts
    for k, v in b.items():
        if k in d:
            dv = d[k]
            note = ""
            too_high = dv > 2 * v + 1 if v else dv > 1
            too_low = bool(v) and dv < 0.5 * v - 1 and k not in HIGHER_ONLY
            if enough and too_high:
                note = "  <- above your baseline" if v else "  <- you rarely use this"
            elif enough and too_low:
                note = "  <- below your baseline"
            rows.append(f"  {k:<40}{dv:>9}  baseline {v}{note}")
    return rows


def main() -> int:
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("path", help="text, markdown, html or .docx file; - for stdin")
    ap.add_argument("--profile", help="voice-profile.md with voice-targets / voice-baseline JSON blocks")
    ap.add_argument("--json", action="store_true")
    ap.add_argument("--all", action="store_true", help="list every finding instead of the first few per label")
    ap.add_argument("--cap", type=int, default=6, help="findings shown per label (default 6)")
    ap.add_argument("--fingerprint", action="store_true", help="print only the stylometric fingerprint")
    a = ap.parse_args()

    text = vl.read_text(a.path)
    targets, baseline = vl.load_profile_blocks(a.profile) if a.profile else ({}, {})
    if a.fingerprint:
        print(json.dumps(vl.fingerprint(text), indent=2))
        return 0
    r = vl.analyze(text, targets)
    r["_fingerprint"] = vl.fingerprint(text)
    if a.json:
        print(json.dumps(r, indent=2))
    else:
        print(render(a.path, r, baseline, a.all, a.cap))
    return 0


if __name__ == "__main__":
    sys.exit(main())
