# Text hygiene and boundaries

## Unicode pass

`scripts/unicode/clean_text.py` is vendored unchanged from the `clean-user-facing-text` skill in the watermarks-remover repo (MIT, Guillaume Meyer and contributors). It removes invisible and format characters that ride along with machine-generated text: zero-width spaces and joiners, bidi controls, tag characters, stray variation selectors, and similar carriers. They break copy and paste, search, diffs, and sometimes PDF conversion in submission portals, so removing them is plain hygiene.

Run it on text and markdown files, before the rewrite and again on the result:

```bash
python3 -I "SKILL_DIR/scripts/unicode/clean_text.py" INPUT -o OUTPUT --stats --no-normalize-spaces
```

- Keep `--no-normalize-spaces` by default so non-breaking spaces between numbers and units survive.
- Do not use `--aggressive-homoglyphs`, `--nfkc` or `--strip-emoji-glue` unless Jake asks; they can damage Greek letters, symbols and non-English text.
- Do not pass .docx, PDF or images. For a .docx, extract the text, clean and rewrite it, then return markdown (convert back with pandoc only if it is available).
- The script does not touch em dashes or curly quotes; those are style decisions handled in the rewrite.
- If Python or the script fails, say so and stop. Do not claim a cleaning pass that did not run.

## What this plugin does not do

The watermarks-remover repo also ships a statistical-watermark reduction pass (repeated paraphrase, back-translation and outline-then-regenerate loops) and a detector-score gauge. Neither is included. This plugin rewrites toward Jake's measured voice and his rules, which changes word choice heavily as a side effect, but it does not run rewrite loops aimed at defeating AI detectors and makes no claim about what any detector will conclude.

## The substance stays Jake's

NIH notice NOT-OD-25-132 (effective for applications submitted on or after September 25, 2025, and covering fellowship applications) says NIH will not consider applications, or sections of applications, substantially developed by AI to be the applicant's original ideas, and that NIH uses AI-detection technology and can act after award. The workflow this plugin supports is Jake's ideas, data and argument, with an AI assistant (Claude, or a Kilo agent on Arc) helping draft and edit and Jake rewriting before submission. Keep it that way:

- Draft from Jake's notes, outlines, data and prior text. Do not originate aims, hypotheses or interpretations he has not given.
- Never invent results, numbers, citations, collaborators or preliminary data. Leave `[ADD: ...]` placeholders.
- Preserve any AI-use disclosure a funder, journal or institution requires.
