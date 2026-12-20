# AI tells to strip

Machine-drafted prose converges on a narrow set of moves. In fiction this is measurable: AI narrators state the theme far more often than human authors (77% versus 52%), and reach for vague allusion where humans name a specific source (72% versus 50%). The grant-prose analogues are below.

Run these as a counting pass first (`scripts/tell_count.py`), then a reading pass. The tells are invisible sentence by sentence and obvious in aggregate. The script finds and counts; deciding whether a flagged instance earns its place is a reading job.

Part A is Jake's list, in priority order. Part B merges the humanizer catalog (blader/humanizer, from Wikipedia's "Signs of AI writing") for the patterns Part A does not already cover.

## Part A. Jake's seven

### 1. Over-determination: telling the reader what to conclude

The strongest signal. It shows up as a closing sentence that restates the paragraph's significance in abstract terms, or a clause that instructs the reader how to weigh what they just read. Delete these; the preceding sentences already did the work.

- Cut: "and that convergence is the point of the laboratory rather than an ambition attached to it"
- Cut: "This is deliberately a single question with a binary answer, and it is the hinge of the program."
- Cut aphoristic closers in general. A section that ends on a line that would fit on a poster is doing rhetoric instead of argument.

The script flags instruction phrases ("is the point of", "is the hinge of", "this is deliberately", "this matters", "in other words") and lists paragraph-final sentences with no number or citation that open with This/These/Together/Thus or lean on abstract nouns (point, goal, foundation, framework, value). Read each closer: if it adds a fact or consequence, keep it; if it restates, cut it. Jake's own "This/These + specific noun" openers are fine (see the voice profile).

### 2. The antithetical reframe

Defining by negation: X rather than Y, not X but Y, X not Y. One or two per document is style; more is a tic. Count every "rather than" and keep only those where Y is a real alternative a reader might have assumed.

- Earns it (methodological contrast): "the full-length protein is expressed rather than the peptide pulsed"
- Does not (abstract reframe): "practical rather than conceptual", "necessary rather than conventional", "predictable rather than incidental"

Target: under 8 per 3,000 words. Jake's own rate in his papers is about one per 6,000 words, so the cap is a ceiling, not a quota. Also check the split form ("This does not mean X. It means Y.") and the clipped tail (", not Y.").

Fix: state the positive claim directly. If the contrast is real, keep it and make both halves concrete.

### 3. Vague attribution where a name belongs

AI hedges toward "the field has begun", "studies have shown", "recent work suggests", "proteomic surveys have identified". Experts name the method, the group, the assay, the number. Every vague attribution is a place where a specific one would be more credible and usually shorter. Name Jake's own tools by name. Name the collaborator whose data he holds.

The script marks a vague attribution as `flag` when the sentence has no citation and `check` when it has one. Jake's papers do use "A recent study indicated..." with a citation; the fix there is to put the specific finding or system into the sentence, not to delete the attribution. Never invent a group, method or number to fill the gap. Leave `[ADD: which group / which assay]` for Jake.

### 4. Tidy causal chains

AI writes every result as leading cleanly to the next, with no loose ends. Reviewers read unbroken tidiness as naivety. Where a real discontinuity exists, say so in a clause.

The script reports causal connectors (thereby, in turn, leading to, thus, which will allow) against discontinuity markers (however, although, unclear, not yet, did not) per 1,000 words and flags TIDY when the first is high and the second low. A "which in turn allows us to... thereby establishing" chain is the classic form. Break it, and if the source mentions an unknown, a failed approach or an untested assumption, give it a clause.

### 5. Thematic over-unity

AI makes every element serve one central concern. A program description needs some of this, but if every paragraph lands on the same note the thesis starts to look retrofitted. Let at least one direction stand on its own merits without being tied back.

The script lists content words that recur in 40% or more of paragraph closers. If "mutagenesis" or "program" closes most paragraphs, pick one direction and end it on its own result instead.

### 6. Lexical and punctuation tells

No em dashes. Replace each with a period, comma, colon or parentheses, or rebuild the sentence. Closed en dashes in ranges and compounds (28–34, dose–response) are fine.

Banned: delve, tapestry, landscape, realm, navigate, underscore, crucial, pivotal, testament, leverage (as a verb), "it is worth noting", "it is important to", "not only ... but also".

"Landscape" is common in cancer genomics ("mutational landscape"). It is still on the list; write "the mutations in", "the spectrum of" or name the signatures.

Stock words to check (the script marks them `check`): additionally, furthermore, moreover, notably, importantly, interestingly, ultimately, align with, bolster, enhance, foster, garner, highlight (verb), interplay, intricate, meticulous, showcase, seamless, multifaceted, myriad, paradigm, holistic, unlock, unravel, unveil, shed light, cutting-edge, groundbreaking, transformative, unprecedented, harness, nuanced, comprehensive, overarching, uniquely positioned, poised to, at the forefront. "Robust", "novel", "critical" and "key" have legitimate technical uses (robust expression, key resources); keep those, cut the decorative ones.

### 7. Sentence-rhythm uniformity

Machine prose clusters tightly around one length. Check the distribution, not just the mean: a document where most sentences fall within a few words of each other reads flat even when the mean is right. Vary deliberately.

The script reports the coefficient of variation, the share of sentences within 3 words of the median, and the longest run of consecutive sentences inside a 6-word window. Jake's own writing: CV 0.42, 22% near the median, longest run 5. Fix a flat stretch by merging two short sentences into one that carries a subordinate clause, or by giving a key result its own short sentence.

### Note on transfer

The fiction findings about flashbacks, fourth-wall breaks, morally ambiguous protagonists and subplot structure have no grant analogue. Do not import them.

## Part B. Other tells (merged from the humanizer catalog)

Act on these when they appear alongside other tells; most are weak alone.

- **Staged run-up.** "Here's the thing", "Let's explore", "At its core", "The real question is". Delete the run-up and start with the point.
- **Arguing with no one.** "This isn't about X", "To be clear", "One might be tempted to". Remove the defense of a position nobody raised.
- **Forced triads.** Lists of three for rhythm, three parallel examples, three short facts and a lesson. Keep three items only when there are three real items.
- **Repeated sentence openings.** Several sentences in a row starting the same way. Merge or vary. Jake's own This/These threading is the exception when each points to a specific noun.
- **Stacked qualifiers.** "could potentially possibly". One hedge, at the rung the evidence supports.
- **Hyphenated pairs after the noun.** "the data are high-quality" becomes "the data are high quality"; keep the hyphen before a noun.
- **Inflated significance.** "paves the way", "sets the stage", "opens new avenues", "a new era", "broader implications", "lasting impact". Keep the fact, drop the significance, end on the last concrete fact.
- **Vague connection.** "associated with", "linked to", "tied to" where the source says what the relationship is. Name it. If the source does not say, keep the neutral wording.
- **-ing riders.** ", highlighting...", ", underscoring...", ", ensuring...", ", reflecting..." bolted onto a fact. Cut, or make it a sentence with a subject that actually does the thing.
- **Sales language.** rich, profound, renowned, breathtaking, diverse array, in the heart of. State what the thing is.
- **Borrowed authority.** Unnamed experts, lists of prestige outlets. Same fix as tell 3.
- **Avoiding is, are, has.** "serves as", "stands as", "functions as", "boasts", "features". Use is, are, has.
- **Formatting by rule.** Bold on every item, bold-label bullet lists, title-case headings, emoji or arrows, a horizontal rule between every section. Use sentence-case headings; turn labeled lists into prose when the labels carry no information.
- **Curly quotes.** Weak alone; straighten only when the target format uses straight quotes.
- **Chatbot residue.** "I hope this helps", "Certainly!", "Let me know if...". Remove the wrapper, keep the content.
- **Knowledge-limit disclaimers and guesses.** "not widely documented", "likely began". State what the source does not show, or cut.
- **Heading echo.** A first sentence that repeats the heading. Delete it.
- **Writing about the document.** "The table below compares", "this section is organized by". Cut unless the reader cannot infer it.
- **Wrong reader.** In a reply (PR comment, email), rebuilding background the reader already has and putting the decision last. Lead with the decision and the one fact the reader lacks.

## When not to act

Leave a watched word alone inside a quotation, a title, a proper name, a defined technical term, or a passage that discusses the phrase rather than uses it. Keep a contrast that corrects a belief reviewers actually hold. Keep a closer that adds a new fact or consequence. Text written before November 30, 2022 is not AI-written; use it as evidence of Jake's voice, not as something to fix.

Several tells together are the safeguard against false positives. One "however" is not a pattern.
