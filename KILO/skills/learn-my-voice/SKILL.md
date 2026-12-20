---
name: learn-my-voice
description: "This skill should be used when Jake says \"learn from my edits\", \"here's how I rewrote it\", \"update my voice profile\", \"add this to my style\", or shares an AI draft (Kilo's or Claude's) alongside the version he edited, or shares text he wrote himself (papers, old grants, READMEs) to sharpen the profile. Compares drafts with Jake's finals, measures his own samples, and turns recurring patterns into confirmed rules in the voice profile used by the jakes-voice skill.\n"
metadata:
  version: "0.1.0"
---

# Learn Jake's voice

Every edit Jake makes to a draft is evidence of his voice. Turn that evidence into rules he confirms, so the next draft needs fewer edits.

## Paths

The jakes-voice skill holds the scripts and the bundled profile. Its folder is a sibling of this one (normally `~/.kilo/skills/jakes-voice`); call it `VOICE`. Scripts are in `VOICE/scripts/` and need Python 3.8+ (the `agentic-arc` env's `python3`, not Arc's `/usr/bin/python3`). The live profile is `~/.kilo/jakes-voice/voice-profile.md`; if it does not exist yet, start from the bundled `VOICE/shared/voice-profile.md`. Call the live copy `PROFILE`.

## 1. Gather evidence

Two kinds of evidence, best first:

1. **Draft and final pairs.** An AI draft and Jake's edited version of the same text. If Jake shares only his final, find the draft earlier in the conversation or ask him for it. Pairs show exactly what he changes.
2. **Samples.** Text Jake wrote himself: papers, theses, old grants, READMEs, comments. Text dated before November 30, 2022 is certainly unassisted. Ask whether co-authors edited it heavily; note it if so.

Save each file in the working directory. Files can be .txt, .md or .docx.

## 2. Measure

For one pair:

```bash
python3 -I VOICE/scripts/edit_diff.py draft.md final.md
```

For several pairs, pool them so recurring edits stand out. Write a `pairs.txt` with one `draft<TAB>final` path pair per line:

```bash
python3 -I VOICE/scripts/edit_diff.py --pairs pairs.txt
```

For samples:

```bash
python3 -I VOICE/scripts/tell_count.py sample.md --fingerprint
```

Add `--json` to either script to work with the numbers directly.

## 3. Interpret

Read the CANDIDATE RULES, METRIC SHIFT, WORD SWAPS, SENTENCES CUT and SENTENCES JAKE WROTE FRESH sections. Turn them into proposed changes, each with its evidence count:

- **Substitutions**: a word or phrase Jake replaces the same way at least twice ("utilize" to "use").
- **Never-uses**: a word or construction he removes every time it appears, in at least two pairs.
- **Structural habits**: which sentences he cuts (paragraph closers, restatements), whether he splits or merges sentences, where he moves the main claim, whether he adds caveats.
- **Rhythm and punctuation**: a consistent shift in mean sentence length, spread, parentheses, "which" clauses.
- **Claim level**: moves down or up the ladder.
- **Sample-bank candidates**: sentences he wrote fresh that show his style. Skip any that contain unpublished results, numbers or names that should not sit in a profile file.

A pattern seen once goes to the watch list, not the rules. A pattern that recurs across two or more pairs, or that Jake confirms directly, becomes a rule. Separate genuine style from content fixes: if Jake corrected a fact, that is not a voice rule.

For samples, compare the fingerprint with the profile's `voice-baseline` block. Update the baseline only by pooling: weight old and new numbers by word count; never replace the baseline with a single short sample.

## 4. Confirm with Jake

Show the proposed changes as a short list, each with its evidence ("cut a paragraph-closing summary sentence in 5 of 6 paragraphs across 2 pairs"). Ask which to keep in one `question` call, one question per proposed change (keep or skip), at most four per call with the strongest evidence first. In a non-interactive run, where `question` is denied, list the proposals and stop without saving. Record only what he confirms. Never record inferences about his personality, only observable writing choices.

## 5. Save

Update the profile text:

- Add confirmed rules to "Learned from edits" as dated entries: `2026-12-20, 3 pairs: cuts "Taken together, these data..." closers. Confirmed by Jake.`
- Add one-offs to "Watch list"; promote them when they recur, and remove a watch item when a later pair contradicts it.
- Add up to 15 sentences to "Sample bank", rotating the oldest out.
- Update the `voice-targets` block only when Jake asks for a different threshold, and `voice-baseline` only after pooling samples.
- Bump the `Profile version` line (patch number for log entries, minor number for target or baseline changes).

Then write it to `~/.kilo/jakes-voice/voice-profile.md`, creating the folder (and starting from the bundled file) if no live copy exists yet. Never edit the bundled file under the skills folder: the installer replaces it. `$HOME` is shared storage, so every node sees the update.

Tell Jake the path. The same profile drives his Claude plugin (jakes-writing-voice); to carry a change over, he copies the file to `~/.claude/jakes-writing-voice/voice-profile.md` on that machine or folds it into the plugin's `shared/voice-profile.md`.

## 6. Report

Two or three sentences: how many pairs or samples were measured, which rules were added, and where the profile was saved. Mention the next most useful evidence if one gap stands out (for example "no PR-comment pairs yet, so the plain register is still unmeasured").
