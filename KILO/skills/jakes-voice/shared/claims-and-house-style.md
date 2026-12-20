# Claim calibration and house style

## Claim calibration

Use the lowest rung the evidence supports:

is consistent with → suggests → indicates → shows → demonstrates → confirms

- Co-expression nominates; it does not confirm.
- Predicted binding affinity yields candidates, never targets.
- A signature is a pattern, not a source.
- Never put a strong verb on a weak number.
- Prefer "suggesting" to "demonstrating" throughout.

The counting script tallies each rung and flags any sentence where demonstrates, confirms, proves or establishes sits next to weak-evidence cues (co-expression, correlation, association, prediction, binding affinity, in silico, signature, enrichment, candidate, a bare r or p value). It also flags "target" in a sentence about predicted binding, and "signature" used as a cause or source.

How to move down a rung without going limp: keep the number and drop the verb a step. "Co-expression of A and B demonstrates that they interact" becomes "A and B are co-expressed (r = ...), suggesting they may interact". Do not stack hedges ("may potentially suggest"); one hedge at the right rung is enough.

Note that "established" in the developmental sense (methylation patterns are established during gametogenesis) is not a claim verb. The script cannot tell the difference; read it.

## House style

- Gene and mRNA names in italics. Protein names plain and capitalized. A3A and A3B stay plain for readability. In plain text or markdown this cannot be checked automatically; the counting script lists gene-like tokens as a reminder.
- Figure references as (Fig. 4a): abbreviated, period, space, lowercase panel letter, in parentheses.
- "versus", not "vs", in prose.
- Exact numbers wherever they exist. A specific count does more for perceived rigor than any vocabulary choice. When a number would help but is not in the source, leave `[ADD: n]` for Jake. Never estimate or invent one.
- Describe APOBEC3 enzymes as a mutational process, never as oncogenes. They are deaminases whose dysregulation mutates the host genome; cancer follows when those mutations hit a driver gene. Reviewers misread this repeatedly.
- Institution naming: UT Health San Antonio and UTSA merged in 2026. Write "UT San Antonio" throughout. This includes Jake's own PhD institution when it appears in a biosketch or training narrative, unless the document needs the historical name (a degree certificate, a citation).
- "Significant" and "significantly" mean statistical significance. Use them only with the statistic in the sentence or the figure it points to.
- Vague quantities (many, several, numerous, a number of, various) get the exact count when it exists.

## Figures

- Hex codes for all colors.
- 28 to 34 pt text in the source file.
- Export as both PDF and PNG at 300 DPI.
