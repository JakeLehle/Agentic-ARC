# Voice profile: Jake Lehle

Read this before writing anything Jake will put his name on. Both skills in this plugin use it. A correction recorded here should never have to be made twice.

## Where the live copy lives

Installed copies of this file are replaced on update, so learned updates are saved elsewhere. Look in this order and use the first one found:

1. `~/.kilo/jakes-voice/voice-profile.md` (Kilo agents on Arc, from the Agentic-ARC kit)
2. `~/.claude/jakes-writing-voice/voice-profile.md` (Claude Code or any session with a writable home directory)
3. A Project doc named `jakes-voice-profile.md` (claude.ai sessions attached to a Project, read with the Projects tool)
4. This bundled file

When this bundled file is newer than the live copy (compare the `Profile version` lines), tell Jake and offer to merge.

Profile version: 0.1.0 (2026-12-13)

## Who is writing

Postdoctoral researcher working on HPV16-driven head and neck squamous cell carcinoma, APOBEC3B-mediated mutagenesis and tumor immunology, with a PhD in developmental biology and epigenetics and a computational biology toolkit. Writes NIH fellowship and grant sections, papers, GitHub READMEs, conda-forge PR comments and lab documentation.

## Register by genre

| Genre | Register |
| --- | --- |
| Grant, fellowship, paper | Formal, evidence-first. Full house style and claim ladder apply. |
| README, docs, setup guides | Plain and technical. Short declaratives for steps. Code and paths untouched. |
| PR comments, messages | Plain, human, short. Lead with the decision. No headers, no tables, no bold-label summaries. |

Jake has said he dislikes AI-formatted summaries built from headers and tables, and wants plain, human-sounding prose, especially in PR comments. He also wants the reasoning behind a decision, not only the instruction.

## Measured baseline (writing from before AI drafting tools)

Source: his two first-author papers with John McCarrey, a 2020 review in Environmental Epigenetics (all prose) and the Introduction, Discussion and Conclusion of a 2023 methods paper in Biology Methods and Protocols. 12,205 words, 376 sentences. Co-author edits are baked in, so treat these as Jake's formal register, not a pure sample.

What the numbers say:

- Long, clause-rich sentences. Mean 32.5 words, median 31, middle half 23 to 38 words, 10th percentile 17. Only 4% of sentences are under 15 words.
- Real spread. Coefficient of variation 0.42; only 22% of sentences fall within 3 words of the median; the longest run of same-length sentences is 5. The spread is the target to protect. Page limits push grant sentences shorter than his papers, which is fine; keep the variation.
- About 6 sentences per paragraph.
- Threads sentences together with a demonstrative plus a specific noun: "These reports", "this phenomenon", "these effects", "this limitation". About 15% of sentences open with This or These. Keep the ones that point at a noun; cut the ones that pass judgment ("This is the hinge...").
- Other common openers: "In" phrases (10% of sentences), "However," (6%), "Thus," (3.5%), "While" and "Although" clauses (4%).
- Adds with "In addition," (10 times in the sample). Almost never uses Additionally, Furthermore or Moreover.
- Gives examples with "such as" (24 times) and uses "and/or" (17 times).
- Inline enumerations with (i), (ii), (iii) inside a sentence for multi-part points.
- Parentheses are frequent (7 per 1,000 words): abbreviations defined at first use, examples, enumerations.
- Nonrestrictive "which" clauses are common (8 per 1,000 words).
- Hedges in moderation (4.5 per 1,000 words), with "potential" and "potentially" as the habitual hedge (37 uses).
- Claim verbs sit low on the ladder: shows/reveals 3.7, suggests 1.5, indicates 1.3, demonstrates 0.4, confirms 0.1 per 1,000 words.
- Antithetical reframes are nearly absent: "rather than" 0.16 per 1,000 words (about one per 6,000 words) and no "not X but Y". The rules cap is 8 per 3,000 words, but his natural rate is close to zero.
- Semicolons and colons are rare (0.16 per 1,000 words each). Em dashes were rare (0.33 per 1,000) and are now banned outright.
- No contractions in formal prose. Passive voice is common in methods and background (about 12 per 1,000 words).

## Never or almost never uses

Additionally, Furthermore, Moreover as openers. "Here, we". "To our knowledge". "To date". Semicolons and colons as rhythm devices. Em dashes. Contractions in formal prose. "Not X but Y" constructions. Plus everything on the banned list in `ai-tells.md`.

## Learned from edits

Each entry: date, evidence (how many draft/final pairs or samples), the rule, and Jake's confirmation. Rules enter here only after they recur across at least two pairs or Jake confirms them directly.

*(No entries yet. Run the learn-my-voice skill on an AI draft and Jake's rewrite of it.)*

## Watch list

One-off edits that may become rules if they recur.

*(Empty.)*

## Sample bank

Short sentences Jake wrote himself, chosen for style rather than content. No unpublished results or numbers. Keep at most 15; rotate the oldest out.

*(Empty. learn-my-voice fills this from sentences Jake writes fresh when he edits a draft.)*

## Machine-readable blocks

The counting script reads these. Targets come from Jake's stated rules, with rhythm thresholds set from his measured baseline.

```json voice-targets
{
  "rather_than_per_3000_max": 8,
  "em_dash_max": 0,
  "jake_banned_max": 0,
  "vague_attribution_max": 0,
  "sentence_cv_min": 0.38,
  "share_within3_max": 0.30,
  "flat_run_max": 5
}
```

```json voice-baseline
{
  "source": "Lehle & McCarrey 2020 Environ Epigenet (full prose) + 2023 Biol Methods Protoc (Introduction, Discussion, Conclusion); 12,205 words, 376 sentences",
  "sentence_length": {"mean": 32.5, "median": 31.0, "sd": 13.7, "cv": 0.421, "p10": 17.0, "p25": 23.0, "p75": 38.2, "p90": 49.5, "share_within3_of_median": 0.223, "longest_flat_run": 5},
  "sentences_per_paragraph": 5.8,
  "per_1000_words": {
    "rather than": 0.16, "not X but Y / not just": 0.0, "semicolons": 0.16, "colons": 0.16,
    "parentheses": 7.05, "commas": 43.02, "em dashes": 0.33, "however": 1.97, "although/though": 0.57,
    "but": 0.82, "thus/therefore/hence": 1.47, "which": 7.95, "that": 14.26,
    "hedges (may/might/could/likely...)": 4.51, "passive (approx.)": 12.29, "contractions": 0.0,
    "suggest": 1.47, "indicate": 1.31, "show/reveal": 3.69, "demonstrate": 0.41, "confirm": 0.08,
    "jake banned words": 0.4
  }
}
```
