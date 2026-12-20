#!/usr/bin/env python3
"""Compare a Claude draft with Jake's edited final and report what his edits
change: rhythm and punctuation shifts, tells removed, sentences cut or written
fresh, and recurring word swaps. This is the evidence the learn-my-voice skill
turns into profile rules.

Usage:
  python3 edit_diff.py DRAFT FINAL [--json] [--cap 12]
  python3 edit_diff.py --pairs pairs.txt      # one "draft<TAB>final" path pair per line, pooled

Files can be .txt, .md or .docx.
"""

from __future__ import annotations

import argparse
import json
import os
import re
import sys
from collections import Counter
from difflib import SequenceMatcher

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import voicelib as vl  # noqa: E402

TOKEN = re.compile(r"\w+(?:['’\-]\w+)*|[^\w\s]")
FUNCTION_WORDS = vl.STOP


def toks(s: str) -> list[str]:
    return TOKEN.findall(s)


def detok(ts: list[str]) -> str:
    out = ""
    for t in ts:
        if out and not (t in ",.;:!?)]%" or out.endswith(("(", "[", "-"))):
            out += " "
        out += t
    return out


def norm(s: str) -> str:
    return re.sub(r"\s+", " ", s.strip().lower())


def align_sentences(a: list[vl.Sentence], b: list[vl.Sentence]):
    """Yield (kind, draft_sentence|None, final_sentence|None)."""
    sm = SequenceMatcher(a=[norm(s.text) for s in a], b=[norm(s.text) for s in b], autojunk=False)
    for op, i1, i2, j1, j2 in sm.get_opcodes():
        if op == "equal":
            for k in range(i2 - i1):
                yield "unchanged", a[i1 + k], b[j1 + k]
            continue
        da, fb = list(a[i1:i2]), list(b[j1:j2])
        used = set()
        for s in da:
            best, best_r = None, 0.0
            for j, t in enumerate(fb):
                if j in used:
                    continue
                r = SequenceMatcher(a=toks(s.text.lower()), b=toks(t.text.lower()), autojunk=False).ratio()
                if r > best_r:
                    best, best_r = j, r
            if best is not None and best_r >= 0.45:
                used.add(best)
                yield "edited", s, fb[best]
            else:
                yield "deleted", s, None
        for j, t in enumerate(fb):
            if j not in used:
                yield "added", None, t


def word_edits(pairs):
    swaps, deleted, inserted = Counter(), Counter(), Counter()
    for d, f in pairs:
        a, b = toks(d.text), toks(f.text)
        sm = SequenceMatcher(a=[x.lower() for x in a], b=[x.lower() for x in b], autojunk=False)
        for op, i1, i2, j1, j2 in sm.get_opcodes():
            left, right = detok(a[i1:i2]), detok(b[j1:j2])
            if op == "replace" and (i2 - i1) <= 6 and (j2 - j1) <= 6:
                swaps[(left, right)] += 1
            elif op == "delete" and (i2 - i1) <= 8:
                deleted[left] += 1
            elif op == "insert" and (j2 - j1) <= 8:
                inserted[right] += 1
    return swaps, deleted, inserted


def lexical_shift(draft_text: str, final_text: str) -> tuple[list, list]:
    dw = Counter(w.lower() for w in vl.words(draft_text))
    fw = Counter(w.lower() for w in vl.words(final_text))
    dropped = [(w, c, fw.get(w, 0)) for w, c in dw.items() if c >= 2 and fw.get(w, 0) == 0 and w not in FUNCTION_WORDS and not w.isdigit()]
    gained = [(w, c, dw.get(w, 0)) for w, c in fw.items() if c >= 2 and dw.get(w, 0) == 0 and w not in FUNCTION_WORDS and not w.isdigit()]
    return sorted(dropped, key=lambda x: -x[1]), sorted(gained, key=lambda x: -x[1])


def tells_of(sentence_text: str) -> list[str]:
    r = vl.analyze(sentence_text)
    return sorted({h["label"] for h in r["hits"] if h["severity"] == "flag"})


def compare(draft_text: str, final_text: str) -> dict:
    _, ds = vl.segment(draft_text)
    _, fs = vl.segment(final_text)
    rows = list(align_sentences(ds, fs))
    kinds = Counter(k for k, _, _ in rows)
    deleted = [d for k, d, _ in rows if k == "deleted"]
    added = [f for k, _, f in rows if k == "added"]
    edited = [(d, f) for k, d, f in rows if k == "edited"]
    swaps, del_phr, ins_phr = word_edits(edited)
    dropped, gained = lexical_shift(draft_text, final_text)

    fd, ff = vl.fingerprint(draft_text), vl.fingerprint(final_text)
    ad, af = vl.analyze(draft_text), vl.analyze(final_text)

    metric_shift = {}
    for k in ("mean", "median", "sd", "cv", "p10", "p90", "share_within3_of_median"):
        if k in fd["sentence_length"] and k in ff["sentence_length"]:
            metric_shift[f"sentence {k}"] = (fd["sentence_length"][k], ff["sentence_length"][k])
    for k, v in fd["per_1000_words"].items():
        metric_shift[k + " /1k"] = (v, ff["per_1000_words"].get(k, 0))
    metric_shift["sentences per paragraph"] = (fd["sentences_per_paragraph"]["mean"], ff["sentences_per_paragraph"]["mean"])
    metric_shift["mean word length"] = (fd["mean_word_length"], ff["mean_word_length"])

    tell_shift = {
        "rather than": (ad["scorecard"]["rather_than"]["count"], af["scorecard"]["rather_than"]["count"]),
        "all reframes": (ad["scorecard"]["all_reframes"], af["scorecard"]["all_reframes"]),
        "dashes": (ad["scorecard"]["dashes"]["count"], af["scorecard"]["dashes"]["count"]),
        "banned words": (ad["scorecard"]["jake_banned_words"]["count"], af["scorecard"]["jake_banned_words"]["count"]),
        "vague attribution": (ad["scorecard"]["vague_attribution_unsourced"]["count"], af["scorecard"]["vague_attribution_unsourced"]["count"]),
        "claim ladder": (ad["scorecard"]["claim_ladder"], af["scorecard"]["claim_ladder"]),
    }

    deleted_info = [{"text": d.text, "paragraph_closer": d.last_in_para and d.n_in_para >= 2, "tells": tells_of(d.text)} for d in deleted]
    closers_cut = sum(1 for x in deleted_info if x["paragraph_closer"])

    candidates = []
    for (a, b), c in swaps.most_common():
        if c >= 2:
            candidates.append(f"substitution seen {c}x: '{a}' -> '{b}'")
    for w, c, _ in dropped[:15]:
        candidates.append(f"word used {c}x in draft, 0x after your edit: '{w}'")
    for phrase, c in del_phr.most_common():
        if c >= 2 and phrase.lower() not in FUNCTION_WORDS and len(phrase) > 2:
            candidates.append(f"phrase cut {c}x: '{phrase}'")
    if deleted_info and closers_cut / max(1, len(deleted_info)) >= 0.4 and closers_cut >= 2:
        candidates.append(f"{closers_cut} of {len(deleted_info)} sentences you cut were paragraph closers (over-determination)")
    dm, fm = metric_shift.get("sentence mean", (0, 0))
    if abs(fm - dm) >= 2:
        candidates.append(f"your edits moved mean sentence length {dm} -> {fm} words")
    for k, (a, b) in tell_shift.items():
        if k != "claim ladder" and a > b:
            candidates.append(f"{k}: {a} -> {b}")
    la, lb = tell_shift["claim ladder"]
    strong_a = la["demonstrates"] + la["confirms"] + la["proves / establishes"]
    strong_b = lb["demonstrates"] + lb["confirms"] + lb["proves / establishes"]
    if strong_a > strong_b:
        candidates.append(f"strong claim verbs (demonstrate/confirm/prove/establish): {strong_a} -> {strong_b}")

    return {
        "draft_words": fd["words"], "final_words": ff["words"],
        "sentences": dict(kinds), "metric_shift": metric_shift, "tell_shift": tell_shift,
        "deleted_sentences": deleted_info,
        "jake_written_sentences": [f.text for f in added],
        "edited_pairs": [{"draft": d.text, "final": f.text} for d, f in edited],
        "swaps": [{"from": a, "to": b, "count": c} for (a, b), c in swaps.most_common()],
        "phrases_cut": del_phr.most_common(40), "phrases_added": ins_phr.most_common(40),
        "words_dropped": dropped[:40], "words_gained": gained[:40],
        "candidate_rules": candidates,
    }


def render(r: dict, cap: int) -> str:
    out = [f"Draft {r['draft_words']:,} words -> final {r['final_words']:,} words",
           "Sentences: " + ", ".join(f"{k} {v}" for k, v in sorted(r["sentences"].items())), ""]
    out.append("CANDIDATE RULES (evidence for the voice profile; confirm with Jake before saving)")
    out += [f"  - {c}" for c in r["candidate_rules"]] or ["  (none strong enough yet; pool more pairs)"]
    out.append("\nMETRIC SHIFT draft -> final")
    for k, (a, b) in r["metric_shift"].items():
        if a != b:
            out.append(f"  {k:<42}{a:>8} -> {b}")
    out.append("\nTELLS draft -> final")
    for k, (a, b) in r["tell_shift"].items():
        if k == "claim ladder":
            out.append("  claim ladder: " + ", ".join(f"{x} {a[x]}->{b[x]}" for x in a if a[x] or b[x]))
        else:
            out.append(f"  {k:<42}{a:>8} -> {b}")
    if r["swaps"]:
        out.append("\nWORD SWAPS")
        for s in r["swaps"][:cap * 2]:
            out.append(f"  {s['count']}x  '{s['from']}' -> '{s['to']}'")
    if r["deleted_sentences"]:
        out.append(f"\nSENTENCES CUT ({len(r['deleted_sentences'])})")
        for d in r["deleted_sentences"][:cap]:
            tag = "closer" if d["paragraph_closer"] else "body"
            tells = ("; tells: " + ", ".join(d["tells"])) if d["tells"] else ""
            out.append(f"  [{tag}{tells}] {d['text'][:220]}")
    if r["jake_written_sentences"]:
        out.append(f"\nSENTENCES JAKE WROTE FRESH ({len(r['jake_written_sentences'])}) - pure voice samples")
        for s in r["jake_written_sentences"][:cap]:
            out.append(f"  {s[:240]}")
    if r["edited_pairs"]:
        out.append(f"\nEDITED SENTENCES ({len(r['edited_pairs'])}), first {min(cap, len(r['edited_pairs']))}")
        for p in r["edited_pairs"][:cap]:
            out.append(f"  - {p['draft'][:220]}\n  + {p['final'][:220]}")
    return "\n".join(out)


def main() -> int:
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("draft", nargs="?")
    ap.add_argument("final", nargs="?")
    ap.add_argument("--pairs", help="file listing draft<TAB>final path pairs; texts are pooled")
    ap.add_argument("--json", action="store_true")
    ap.add_argument("--cap", type=int, default=10)
    a = ap.parse_args()
    if a.pairs:
        drafts, finals = [], []
        for line in open(a.pairs, encoding="utf-8"):
            if line.strip() and not line.startswith("#"):
                d, f = line.rstrip("\n").split("\t")[:2]
                drafts.append(vl.read_text(d.strip()))
                finals.append(vl.read_text(f.strip()))
        draft_text, final_text = "\n\n".join(drafts), "\n\n".join(finals)
    elif a.draft and a.final:
        draft_text, final_text = vl.read_text(a.draft), vl.read_text(a.final)
    else:
        ap.error("give DRAFT FINAL or --pairs")
    r = compare(draft_text, final_text)
    print(json.dumps(r, indent=2, default=list) if a.json else render(r, a.cap))
    return 0


if __name__ == "__main__":
    sys.exit(main())
