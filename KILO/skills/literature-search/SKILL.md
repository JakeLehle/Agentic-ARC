---
name: literature-search
description: Find, screen and summarize papers from PubMed, and check citations. Use for a literature review, a background section, "what is known about X", finding a paper or PMID, or verifying that a reference is real and says what it is cited for.
---

# Literature search

Facts come from the records you fetched, never from memory. A paper you have not fetched does not
get cited.

## 1. Agree on the question

For anything beyond a quick lookup, write down first: the question (population or system, exposure or
method, outcome), the years, what counts as in and out, and how thorough to be. Default is a
**scoping** review: a map of what is there. Call it **systematic** only if the user asked for one and
the criteria were fixed before searching.

## 2. Search and log

`S=~/.kilo/skills/literature-search/scripts/pubmed.py`

```bash
python3 $S search "(circadian rhythm[mh] OR circadian[tiab]) AND single-cell[tiab] AND 2023:2026[dp]" \
    -n 50 --out refs.jsonl --log search_log.md
python3 $S get 35486828 33264437          # abstracts, DOI, publication types
```

- Read the line `PubMed read the query as:`. It shows how PubMed changed your terms, and `NOT FOUND`
  lists words it ignored. Fix the query if that is not what you meant.
- Tags: `[tiab]` title/abstract, `[ti]` title, `[mh]` MeSH, `[majr]` main MeSH topic, `[au]`, `[ta]`
  journal, `[pt]` type (`review`, `meta-analysis`, `randomized controlled trial`), `[dp]` years
  (`2023:2026[dp]`), `[la]` language.
- New topics have few MeSH terms yet: combine `[mh]` with `[tiab]` synonyms, joined by OR.
- Thousands of matches: narrow the question, don't read the first 50 and stop. Under about 10: add
  synonyms.
- PubMed covers biomedicine. For methods and computing also search bioRxiv or arXiv, and say which
  databases you did not search.
- `NCBI_API_KEY` in the environment allows a faster rate. Never write the key into a file or `brain`.

## 3. Screen

Title first, then abstract, then full text for the papers that carry the argument. Keep one table
with the PMID, keep or drop, and the reason. Records marked `[RETRACTED]` are out, unless the retraction is
the point.

## 4. Write it up

- Group by theme, not paper by paper. Say where studies disagree, and which evidence is weak or single-source.
- Label reviews, preprints and primary studies. An abstract alone supports only what the abstract says:
  mark those claims "abstract only".
- Each claim gets a PMID or DOI. Before finishing, run `get` on every PMID cited and compare the authors,
  year and the claim itself with the record.
- End with the search log, the counts (found, screened, kept) and what was not covered.
- Prose for a paper or grant: `jakes-voice` for the wording. Missing reference: `[ADD: citation]`.

Save in the project: `refs.jsonl`, `search_log.md`, the review. To `brain`, only a query that worked well.
