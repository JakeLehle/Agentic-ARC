"""Shared text analysis for Jake's Writing Voice.

Standard library only. Splits prose into paragraphs and sentences, finds the
AI tells Jake counts (his seven, plus the humanizer catalog), checks claim
calibration and house style, and measures a stylometric fingerprint that can
be compared against Jake's own baseline.

Everything here counts and locates. Nothing here rewrites text: deciding
whether a flagged "rather than" is a real methodological contrast is a reading
job for the model or for Jake.
"""

from __future__ import annotations

import json
import re
import statistics
from collections import Counter
from dataclasses import asdict, dataclass, field

# ---------------------------------------------------------------------------
# Defaults. A ```json voice-targets block in voice-profile.md overrides these.
# ---------------------------------------------------------------------------

DEFAULT_TARGETS: dict = {
    "rather_than_per_3000_max": 8,
    "em_dash_max": 0,
    "jake_banned_max": 0,
    "vague_attribution_max": 0,
    "sentence_cv_min": 0.35,
    "share_within3_max": 0.45,
    "flat_run_max": 4,
}

# ---------------------------------------------------------------------------
# Text preparation
# ---------------------------------------------------------------------------

_ABBREVIATIONS = [
    "e.g.", "i.e.", "et al.", "Figs.", "Fig.", "vs.", "approx.", "ca.", "cf.",
    "Dr.", "Drs.", "Prof.", "St.", "No.", "Nos.", "Ref.", "Refs.", "Eq.",
    "Inc.", "Ltd.", "Co.", "U.S.", "Mr.", "Ms.", "Jr.", "Sr.", "spp.", "sp.",
    "resp.", "Suppl.", "Vol.", "pp.", "a.m.", "p.m.", "Ph.D.", "M.D.",
]
_DOT = "․"  # one dot leader, used as a temporary stand-in

_CITE_NUM = re.compile(r"\s?\[\d+(?:\s*[,–\-]\s*\d+)*\]")
_CITE_AUTHOR = re.compile(
    r"\s?\((?:[A-Z][A-Za-z'\-]+(?: et al\.| and [A-Z][A-Za-z'\-]+)?,? (?:19|20)\d{2}[a-z]?(?:,\s*(?:19|20)\d{2}[a-z]?)*;?\s*)+\)"
)
_SPLIT = re.compile(r"(?:(?<=[.!?])|(?<=[.!?][\"”’)\]]))\s+(?=[\"“(\[]?[A-Z0-9])")
_WORD = re.compile(r"[A-Za-z0-9]+(?:['’\-][A-Za-z0-9]+)*")


def strip_code(text: str) -> str:
    text = re.sub(r"```.*?```", " ", text, flags=re.S)
    text = re.sub(r"`[^`\n]*`", " CODE ", text)
    text = re.sub(r"<[^>\n]+>", " ", text)
    text = re.sub(r"https?://\S+", " URL ", text)
    return text


def _is_heading(line: str) -> bool:
    s = line.strip()
    if not s:
        return False
    if s.startswith("#"):
        return True
    if s.count("|") >= 2 or "\t" in s:
        return True  # table row; not prose
    words = s.split()
    return len(words) <= 12 and len(s) < 90 and not re.search(r"[.?!:;)\]]$", s)


def paragraphs(text: str) -> list[str]:
    """Prose paragraphs, headings and table rows removed."""
    text = strip_code(text).replace("\r\n", "\n")
    out: list[str] = []
    for block in re.split(r"\n\s*\n", text):
        lines = [ln for ln in block.split("\n") if ln.strip()]
        if not lines:
            continue
        mean_len = sum(len(ln) for ln in lines) / len(lines)
        if len(lines) > 1 and mean_len > 150:
            groups = [[ln] for ln in lines]  # one paragraph per long line
        else:
            groups = [lines]
        for g in groups:
            kept = [ln for ln in g if not _is_heading(ln)]
            if not kept:
                continue
            para = " ".join(re.sub(r"^\s*(?:[-*+]|\d+[.)])\s+", "", ln).strip() for ln in kept)
            para = re.sub(r"(\*\*|__)(.+?)\1", r"\2", para)
            para = re.sub(r"(?<![\w*])[*_](\S.*?\S|\S)[*_](?![\w*])", r"\1", para)
            if _WORD.search(para):
                out.append(para.strip())
    return out


def sentences(paragraph: str) -> list[str]:
    p = paragraph
    for ab in _ABBREVIATIONS:
        p = p.replace(ab, ab.replace(".", _DOT))
    parts = [s.strip() for s in _SPLIT.split(p) if s.strip()]
    return [s.replace(_DOT, ".") for s in parts]


def strip_citations(s: str) -> str:
    return _CITE_AUTHOR.sub("", _CITE_NUM.sub("", s))


def words(s: str) -> list[str]:
    s = _CITE_NUM.sub("", s)
    s = _CITE_AUTHOR.sub("", s)
    return _WORD.findall(s)


@dataclass
class Sentence:
    text: str
    para: int  # 1-based paragraph number
    idx: int  # 1-based sentence number within the document
    last_in_para: bool
    n_in_para: int
    n_words: int


def segment(text: str) -> tuple[list[str], list[Sentence]]:
    paras = paragraphs(text)
    sents: list[Sentence] = []
    k = 0
    for pi, p in enumerate(paras, 1):
        ss = sentences(p)
        for j, s in enumerate(ss):
            k += 1
            sents.append(Sentence(s, pi, k, j == len(ss) - 1, len(ss), len(words(s))))
    return paras, sents


# ---------------------------------------------------------------------------
# Pattern tables
# ---------------------------------------------------------------------------

def _rx(p: str) -> re.Pattern:
    return re.compile(p, re.I)


JAKE_BANNED = {
    "delve": _rx(r"\bdelv(?:e|es|ed|ing)\b"),
    "tapestry": _rx(r"\btapestr(?:y|ies)\b"),
    "landscape": _rx(r"\blandscapes?\b"),
    "realm": _rx(r"\brealms?\b"),
    "navigate": _rx(r"\bnavigat(?:e|es|ed|ing)\b"),
    "underscore": _rx(r"\bunderscor(?:e|es|ed|ing)\b"),
    "crucial": _rx(r"\bcrucial(?:ly)?\b"),
    "pivotal": _rx(r"\bpivotal\b"),
    "testament": _rx(r"\btestaments?\b"),
    "leverage": _rx(r"\bleverag(?:e|es|ed|ing)\b"),
    "it is worth noting": _rx(r"\b(?:it is|it's) worth not(?:ing|e)\b"),
    "it is important to": _rx(r"\b(?:it is|it's) (?:important|essential|critical) to\b"),
    "not only ... but also": _rx(r"\bnot only\b[^.;:!?]{0,140}?\bbut also\b"),
}

SOFT_WORDS = {
    "additionally": r"\badditionally\b", "furthermore": r"\bfurthermore\b",
    "moreover": r"\bmoreover\b", "notably": r"\bnotably\b",
    "importantly": r"\bimportantly\b", "interestingly": r"\binterestingly\b",
    "ultimately": r"\bultimately\b", "align with": r"\balign(?:s|ed|ing)? with\b",
    "bolster": r"\bbolster(?:s|ed|ing)?\b", "deep dive": r"\bdeep[- ]dives?\b",
    "enhance": r"\benhanc(?:e|es|ed|ing|ement)\b", "garner": r"\bgarner(?:s|ed|ing)?\b",
    "highlight (verb)": r"\bhighlight(?:s|ed|ing)?\b(?! (?:box|panel))",
    "interplay": r"\binterplay\b", "intricate": r"\bintrica(?:te|cies|cy)\b",
    "meticulous": r"\bmeticulous(?:ly)?\b", "showcase": r"\bshowcas(?:e|es|ed|ing)\b",
    "vibrant": r"\bvibrant\b", "foster": r"\bfoster(?:s|ed|ing)?\b",
    "seamless": r"\bseamless(?:ly)?\b", "multifaceted": r"\bmultifaceted\b",
    "myriad": r"\bmyriad\b", "paradigm": r"\bparadigms?\b", "holistic": r"\bholistic\b",
    "unlock": r"\bunlock(?:s|ed|ing)?\b", "unravel": r"\bunravel(?:s|ed|ing|led|ling)?\b",
    "unveil": r"\bunveil(?:s|ed|ing)?\b", "shed light": r"\bshed(?:s|ding)? (?:new )?light\b",
    "cutting-edge": r"\bcutting[- ]edge\b", "groundbreaking": r"\bgroundbreaking\b",
    "game-changer": r"\bgame[- ]chang(?:er|ing)\b", "transformative": r"\btransformative\b",
    "unprecedented": r"\bunprecedented\b", "harness": r"\bharness(?:es|ed|ing)?\b",
    "nuanced": r"\bnuanced?\b", "comprehensive": r"\bcomprehensive(?:ly)?\b",
    "overarching": r"\boverarching\b", "uniquely positioned": r"\buniquely (?:positioned|suited|poised)\b",
    "poised to": r"\bpoised to\b", "at the forefront": r"\bat the forefront\b",
    "robust (check use)": r"\brobust(?:ly|ness)?\b", "novel (check use)": r"\bnovel\b",
    "critical (check use)": r"\bcritical(?:ly)?\b", "key (adjective)": r"\bkey\b(?! (?:resources?|personnel))",
}
SOFT_WORDS = {k: _rx(v) for k, v in SOFT_WORDS.items()}

OVERDETERMINED = [
    _rx(r"\bis (?:the|a) (?:point|hinge|crux|heart|core|key|linchpin|cornerstone|centerpiece|backbone|foundation|whole point) of\b"),
    _rx(r"\b(?:this|that|it) is (?:deliberately|precisely|exactly|intentionally|purposely)\b"),
    _rx(r"\b(?:that|this) (?:is|was) (?:the|our) (?:point|goal|question|idea|insight|logic)\b"),
    _rx(r"\bwhat (?:matters|this means|this shows|this tells us)\b"),
    _rx(r"\b(?:in other words|put simply|put differently|simply put|in short|in sum|the upshot|the takeaway|the bottom line)\b"),
    _rx(r"\bthis (?:matters|is important|is significant|is critical|is essential)\b"),
    _rx(r"\b(?:rather than|instead of|not) (?:an? )?(?:ambition|afterthought|aspiration|add-on|accessory) (?:attached|bolted|added)\b"),
]
CLOSER_OPENERS = _rx(r"^(?:this|these|together|taken together|thus|ultimately|in this way|collectively|overall|in sum|in short|in turn|accordingly)\b")
CLOSER_ABSTRACT = _rx(
    r"\b(?:point|goal|question|hinge|heart|core|key|foundation|framework|value|promise|significance|importance|"
    r"central|vision|opportunity|gap|need|logic|rationale|strength|power|potential|insight|program|ambition|"
    r"necessary|essential|critical|fundamental|unique|distinct|matters?)\b"
)

REFRAMES = {
    "rather than": _rx(r"\brather than\b"),
    "not just/only/merely/simply": _rx(r"\bnot (?:just|only|merely|simply)\b(?![^.;:!?]{0,140}\bbut also\b)"),
    "not X but Y": _rx(r"\bnot\s+(?:an?\s+|the\s+)?[\w\-]+(?:\s+[\w\-]+){0,4}?,?\s+but\s+(?!also\b)"),
    "X, not Y": _rx(r",\s+not\s+(?:an?\s+|the\s+)?[\w\-]+(?:\s+[\w\-]+){0,3}(?=[.;,)])"),
    "instead of": _rx(r"\binstead of\b"),
    "does not mean / is not about": _rx(r"\b(?:does not|doesn't|is not|isn't) (?:mean|about)\b"),
}

VAGUE_ATTRIBUTION = _rx(
    r"\b(?:studies|reports|analyses|surveys|data) (?:have )?(?:shown|show|suggest(?:ed)?|indicate[sd]?|identified|revealed|demonstrated)\b"
    r"|\brecent (?:work|studies|evidence|reports|data|findings|advances) (?:suggests?|shows?|indicates?|ha(?:s|ve))\b"
    r"|\bthe field (?:has|is)\b"
    r"|\bit (?:has been|was) (?:shown|reported|suggested|proposed|demonstrated|observed|established)\b"
    r"|\bha(?:s|ve) been (?:shown|reported|suggested|proposed|implicated)\b"
    r"|\b(?:a )?(?:growing|large|substantial) body of (?:evidence|work|literature)\b"
    r"|\b(?:emerging|accumulating|mounting|increasing|growing) evidence\b"
    r"|\bevidence (?:suggests|indicates|shows)\b"
    r"|\b(?:previous|prior|earlier|recent) (?:work|studies|reports|research)\b"
    r"|\b(?:proteomic|genomic|transcriptomic|large-scale|pan-cancer|population|epidemiological) (?:surveys|analyses|studies|screens) (?:have|has)\b"
    r"|\b(?:researchers|investigators|scientists|experts|groups) have\b"
    r"|\bit is (?:well )?(?:known|established|accepted|recognized|appreciated)\b"
    r"|\b(?:is|are) widely (?:believed|accepted|thought|recognized)\b"
    r"|\b(?:many|several|numerous|multiple) (?:groups|studies|labs|laboratories|reports|investigators)\b"
    r"|\bthe literature\b"
)
HAS_SOURCE = re.compile(r"\[\d|\(\d|et al\.|\b(?:19|20)\d{2}\b|\b[A-Z][a-z]+ (?:lab|group)\b")

CAUSAL = _rx(
    r"\b(?:thereby|in turn|consequently|as a result|leading to|leads to|led to|resulting in|results in|"
    r"therefore|hence|thus|this (?:will )?(?:enables?|allows?|permits?)|which (?:will|would) (?:allow|enable)|"
    r"will (?:then )?(?:enable|allow) us to)\b"
)
DISCONTINUITY = _rx(
    r"\b(?:however|although|though|whereas|but|unclear|unknown|not yet|remains? (?:unclear|unknown|untested|open|to be)|"
    r"we do not know|it is not clear|open question|unexpected(?:ly)?|surprising(?:ly)?|did not|does not|failed to|"
    r"inconsistent|caveat|limitation|cannot|could not|untested|uncertain|not always|exception)\b"
)

LADDER = [
    ("is consistent with", _rx(r"\b(?:is|are|was|were|be|being|remain|remains) consistent with\b")),
    ("suggests", _rx(r"\bsuggest(?:s|ed|ing)?\b")),
    ("indicates", _rx(r"\bindicat(?:e|es|ed|ing)\b")),
    ("shows / reveals", _rx(r"\b(?:show(?:s|ed|n|ing)?|reveal(?:s|ed|ing)?)\b")),
    ("demonstrates", _rx(r"\bdemonstrat(?:e|es|ed|ing)\b")),
    ("confirms", _rx(r"\bconfirm(?:s|ed|ing)?\b")),
    ("proves / establishes", _rx(r"\b(?:prov(?:e|es|ed|en|ing)|establish(?:es|ed|ing)?)\b")),
]
STRONG_RUNGS = {"demonstrates", "confirms", "proves / establishes"}
WEAK_EVIDENCE = _rx(
    r"\bco-?express\w*|\bcorrelat\w*|\bassociat\w*|\bpredict(?:ed|ion|ions|s)?\b|\bbinding affinit\w*|\bin silico\b|"
    r"\bsignatures?\b|\benrich(?:ed|ment)\b|\bnominat\w*|\bputative\b|\bcandidates?\b|\bdocking\b|"
    r"\bp\s*[<=≤]\s*0?\.\d|\br\s*=\s*-?0?\.\d|\brho\s*=|ρ\s*=|\b(?:OR|HR)\s*=|\btrend\w*"
)
PREDICTED = _rx(r"\bpredict\w*|\bbinding affinit\w*|\bin silico\b|\bdocking\b")
TARGET_WORD = _rx(r"\btargets?\b")
SIGNATURE_SOURCE = _rx(r"\bsignatures?\b.*\b(?:source|caused by|causes?|origin|derived from|responsible for|driven by)\b|\b(?:source|origin)\b.*\bsignatures?\b")

APOBEC = re.compile(r"\b(?:APOBEC3?[A-H]?|A3[A-H])\b")
ONCOGENE = _rx(r"\boncogen\w*|\boncoprotein\w*|\bdrives? (?:tumou?r|cancer)\w*|\bcauses? cancer\b|\btumou?r promot\w*")
VS = re.compile(r"(?<![\w.])vs\.?(?=\s)")
FIGREF = re.compile(r"\b(?:Figures?|Figs?)\.?\s*S?\d+[A-Za-z]?(?:\s*[-–,]\s*[A-Za-z0-9]+)*")
FIGREF_OK = re.compile(r"Figs?\. S?\d+[a-z]?(?:\s*[-–,]\s*[a-z0-9]+)*")
INSTITUTION = re.compile(
    r"\bUT ?Health(?: Science Center)?(?: (?:at )?San Antonio)?\b|\bUTHSCSA\b|\bUTHSA\b|\bUTSA\b|"
    r"\bUniversity of Texas (?:Health Science Center )?at San Antonio\b"
)
VAGUE_QUANT = _rx(r"\b(?:many|several|numerous|a number of|various|a variety of|a majority of|a subset of|a fraction of|a handful of)\b")
SIGNIFICANT = _rx(r"\bsignificant(?:ly)?\b")
HAS_STAT = re.compile(r"\b[pPqQ]\s*[<=≤]|\bFDR\b|\badj\w*\b|\bP\s*=|\bCI\b|±")
GENE_LIKE = re.compile(r"\b(?:[A-Z][A-Z0-9]{1,}[0-9][A-Z0-9]*|[A-Z]{2,}[0-9]+[A-Z]?)\b")
CURLY = re.compile("[“”‘’]")
EM_DASH = re.compile("—|(?<=\\w) -- (?=\\w)|(?<=\\w)--(?=\\w)")
EN_DASH = re.compile("–")

HUMANIZER = {
    "staged opener": _rx(r"^(?:here's|here is) (?:the thing|what)|^let's\b|^at its core\b|^the (?:real|key|central) question\b|^in today's\b|^make no mistake\b|^honestly[,?]|^look,"),
    "chatbot residue": _rx(r"\bI hope this helps\b|^certainly!|\bgreat question\b|\blet me know\b|\bwould you like\b|\bhappy to help\b|\bas an AI\b"),
    "copula dodge (serves as / boasts)": _rx(r"\b(?:serves?|served|stands?|stood|functions?|acts?) as (?:a|an|the)\b|\bboasts?\b"),
    "-ing rider": _rx(r",\s+(?:highlighting|underscoring|emphasizing|emphasising|reflecting|ensuring|fostering|showcasing|cementing|signaling|signalling|paving the way|setting the stage|marking|symbolizing|contributing to)\b"),
    "significance inflation": _rx(r"\bpav(?:es|ed|ing) the way\b|\bsets? the stage\b|\ba new era\b|\bopens? (?:new )?(?:avenues|doors?)\b|\bbroader implications\b|\bfar-reaching\b|\blasting impact\b|\bindelible\b|\bevolving (?:field|landscape)\b"),
    "bold label": re.compile(r"\*\*[^*\n]{1,48}:\*\*|\*\*[^*\n]{1,48}\*\*:"),
}
TRIAD = re.compile(r"\b[\w\-]+(?:\s[\w\-]+){0,2},\s[\w\-]+(?:\s[\w\-]+){0,2},?\s(?:and|or)\s[\w\-]+")

STOP = set(
    "a an the and or but of in on at to for from by with as is are was were be been being this that these those it its "
    "we our us they their them he she his her which who whom whose what when where why how not no than then so such "
    "can could may might will would should must do does did has have had into onto over under between among within "
    "without about across after before during each both either neither more most less least very also only just "
    "here there one two three first second however thus therefore".split()
)

# ---------------------------------------------------------------------------
# Hits and analysis
# ---------------------------------------------------------------------------


@dataclass
class Hit:
    category: str
    label: str
    match: str
    para: int
    sent: int
    context: str
    severity: str = "flag"  # flag | check | info


def _ctx(s: str, m: re.Match | None = None, width: int = 150) -> str:
    if m is None or len(s) <= width:
        return s if len(s) <= width else s[: width - 1] + "…"
    start = max(0, m.start() - width // 2)
    end = min(len(s), start + width)
    return ("…" if start else "") + s[start:end] + ("…" if end < len(s) else "")


def _scan(sents: list[Sentence], cat: str, label: str, rx: re.Pattern, sev: str = "flag") -> list[Hit]:
    hits = []
    for s in sents:
        for m in rx.finditer(s.text):
            hits.append(Hit(cat, label, m.group(0), s.para, s.idx, _ctx(s.text, m), sev))
    return hits


def rhythm(lengths: list[int]) -> dict:
    if len(lengths) < 3:
        return {"status": "too_few_sentences", "n": len(lengths)}
    mean = statistics.mean(lengths)
    sd = statistics.pstdev(lengths)
    med = statistics.median(lengths)
    q = statistics.quantiles(lengths, n=10, method="inclusive")
    q4 = statistics.quantiles(lengths, n=4, method="inclusive")
    within3 = sum(1 for x in lengths if abs(x - med) <= 3) / len(lengths)
    # longest run of consecutive sentences whose lengths sit inside a 6-word window
    best = 1
    for i in range(len(lengths)):
        lo = hi = lengths[i]
        for j in range(i + 1, len(lengths)):
            lo, hi = min(lo, lengths[j]), max(hi, lengths[j])
            if hi - lo > 6:
                break
            best = max(best, j - i + 1)
    buckets = [(1, 9), (10, 14), (15, 19), (20, 24), (25, 29), (30, 39), (40, 999)]
    hist = {f"{a}-{b if b < 999 else ''}".rstrip("-") + ("+" if b == 999 else ""): sum(1 for x in lengths if a <= x <= b) for a, b in buckets}
    return {
        "n": len(lengths), "mean": round(mean, 1), "median": med, "sd": round(sd, 1),
        "cv": round(sd / mean, 3) if mean else 0.0, "p10": round(q[0], 1), "p25": round(q4[0], 1),
        "p75": round(q4[2], 1), "p90": round(q[-1], 1), "min": min(lengths), "max": max(lengths),
        "share_within3_of_median": round(within3, 3), "longest_flat_run": best, "histogram": hist,
    }


def per(count: int, n_words: int, unit: int = 1000) -> float:
    return round(count * unit / n_words, 2) if n_words else 0.0


def analyze(text: str, targets: dict | None = None) -> dict:
    t = dict(DEFAULT_TARGETS)
    if targets:
        t.update({k: v for k, v in targets.items() if k in DEFAULT_TARGETS})
    paras, sents = segment(text)
    n_words = sum(s.n_words for s in sents)
    hits: list[Hit] = []

    # 1. Over-determination
    for s in sents:
        for rx in OVERDETERMINED:
            m = rx.search(s.text)
            if m:
                hits.append(Hit("1 over-determination", "tells the reader what to conclude", m.group(0), s.para, s.idx, _ctx(s.text, m)))
                break
        else:
            if s.last_in_para and s.n_in_para >= 2 and not re.search(r"\d|\(|\[", s.text):
                if CLOSER_OPENERS.search(s.text) or CLOSER_ABSTRACT.search(s.text):
                    hits.append(Hit("1 over-determination", "paragraph closer to read: cut if it only restates", s.text.split()[0], s.para, s.idx, _ctx(s.text), "check"))

    # 2. Antithetical reframes
    for label, rx in REFRAMES.items():
        hits += _scan(sents, "2 antithetical reframe", label, rx, "check" if label == "instead of" else "flag")

    # 3. Vague attribution
    for s in sents:
        for m in VAGUE_ATTRIBUTION.finditer(s.text):
            sev = "check" if HAS_SOURCE.search(s.text) else "flag"
            hits.append(Hit("3 vague attribution", "name the group, method, assay or number", m.group(0), s.para, s.idx, _ctx(s.text, m), sev))

    # 4. Tidy causal chains (rates, reported below) - list causal connectors as info
    causal = _scan(sents, "4 tidy causal chain", "causal connector", CAUSAL, "info")
    discont = _scan(sents, "4 tidy causal chain", "discontinuity marker", DISCONTINUITY, "info")

    # 5. Thematic over-unity: content words that recur across paragraph-final sentences
    finals = [s for s in sents if s.last_in_para and s.n_in_para >= 2]
    unity = []
    if len(finals) >= 4:
        df = Counter()
        for s in finals:
            df.update({w.lower() for w in words(s.text) if w.lower() not in STOP and len(w) > 3 and not w.isdigit()})
        for w, c in df.most_common():
            if c / len(finals) >= 0.4 and c >= 3:
                unity.append({"word": w, "paragraph_closers": c, "of": len(finals)})

    # 6. Lexical and punctuation
    hits += _scan(sents, "6 lexical/punctuation", "em dash", EM_DASH)
    for s in sents:
        for m in EN_DASH.finditer(s.text):
            a, b = s.text[max(0, m.start() - 1): m.start()], s.text[m.end(): m.end() + 1]
            # closed en dashes join ranges and compounds (28–34, dose–response); spaced ones act as dashes
            if a.isspace() or b.isspace():
                hits.append(Hit("6 lexical/punctuation", "en dash used as a dash", "–", s.para, s.idx, _ctx(s.text, m)))
    for label, rx in JAKE_BANNED.items():
        hits += _scan(sents, "6 lexical/punctuation", f"banned: {label}", rx)
    for label, rx in SOFT_WORDS.items():
        hits += _scan(sents, "6 lexical/punctuation", f"stock word: {label}", rx, "check")
    hits += _scan(sents, "6 lexical/punctuation", "curly quote (weak alone)", CURLY, "info")

    # 7. Rhythm
    rh = rhythm([s.n_words for s in sents if s.n_words > 0])

    # Humanizer extras
    for label, rx in HUMANIZER.items():
        hits += _scan(sents, "H other humanizer tells", label, rx)
    triads = _scan(sents, "H other humanizer tells", "triad (keep if three real items)", TRIAD, "info")

    # C. Claim calibration
    ladder = Counter()
    for s in sents:
        rung_hit = None
        for label, rx in LADDER:
            for m in rx.finditer(s.text):
                ladder[label] += 1
                if label in STRONG_RUNGS:
                    rung_hit = (label, m)
        if rung_hit:
            label, m = rung_hit
            if WEAK_EVIDENCE.search(s.text):
                hits.append(Hit("C claim calibration", f"strong verb ({label}) on weak evidence", m.group(0), s.para, s.idx, _ctx(s.text, m)))
            else:
                hits.append(Hit("C claim calibration", f"strong verb ({label}): does the evidence reach this rung?", m.group(0), s.para, s.idx, _ctx(s.text, m), "check"))
        if PREDICTED.search(s.text) and TARGET_WORD.search(s.text):
            hits.append(Hit("C claim calibration", "predicted binding yields candidates, not targets", "target", s.para, s.idx, _ctx(s.text)))
        m = SIGNATURE_SOURCE.search(s.text)
        if m:
            hits.append(Hit("C claim calibration", "a signature is a pattern, not a source", "signature", s.para, s.idx, _ctx(s.text, m), "check"))

    # S. House style
    hits += _scan(sents, "S house style", "write 'versus' in prose", VS)
    for s in sents:
        for m in FIGREF.finditer(s.text):
            g = m.group(0)
            before = s.text[max(0, m.start() - 1): m.start()]
            if not (FIGREF_OK.fullmatch(g) and before in ("(", " ") and "(" in s.text[max(0, m.start() - 30): m.start() + 1]):
                hits.append(Hit("S house style", "figure reference: use (Fig. 4a)", g, s.para, s.idx, _ctx(s.text, m)))
    hits += _scan(sents, "S house style", "institution: write UT San Antonio", INSTITUTION)
    for s in sents:
        if APOBEC.search(s.text):
            m = ONCOGENE.search(s.text)
            if m:
                hits.append(Hit("S house style", "APOBEC3 framed as oncogene: describe a mutational process", m.group(0), s.para, s.idx, _ctx(s.text, m)))
        for m in SIGNIFICANT.finditer(s.text):
            if not HAS_STAT.search(s.text):
                hits.append(Hit("S house style", "'significant' with no statistic in the sentence", m.group(0), s.para, s.idx, _ctx(s.text, m), "check"))
    hits += _scan(sents, "S house style", "vague quantity: give the exact number if it exists", VAGUE_QUANT, "check")

    numerals = sum(len(re.findall(r"\b\d+(?:\.\d+)?%?", s.text)) for s in sents)
    genes = sorted({g for s in sents for g in GENE_LIKE.findall(s.text)})

    rather = sum(1 for h in hits if h.label == "rather than")
    em = sum(1 for h in hits if h.label in ("em dash", "en dash used as a dash"))
    banned = sum(1 for h in hits if h.label.startswith("banned:"))
    vague = sum(1 for h in hits if h.category == "3 vague attribution" and h.severity == "flag")

    def verdict(ok: bool) -> str:
        return "ok" if ok else "OVER"

    scorecard = {
        "rather_than": {"count": rather, "per_3000": per(rather, n_words, 3000), "target_max_per_3000": t["rather_than_per_3000_max"],
                        "status": verdict(per(rather, n_words, 3000) <= t["rather_than_per_3000_max"])},
        "all_reframes": sum(1 for h in hits if h.category == "2 antithetical reframe" and h.severity == "flag"),
        "dashes": {"count": em, "target_max": t["em_dash_max"], "status": verdict(em <= t["em_dash_max"])},
        "jake_banned_words": {"count": banned, "target_max": t["jake_banned_max"], "status": verdict(banned <= t["jake_banned_max"])},
        "vague_attribution_unsourced": {"count": vague, "target_max": t["vague_attribution_max"], "status": verdict(vague <= t["vague_attribution_max"])},
        "causal_per_1000": per(len(causal), n_words), "discontinuity_per_1000": per(len(discont), n_words),
        "triads_per_1000": per(len(triads), n_words),
        "numerals_per_100_words": per(numerals, n_words, 100),
        "claim_ladder": {label: ladder.get(label, 0) for label, _ in LADDER},
    }
    if rh.get("n", 0) >= 12 and "cv" in rh:  # rhythm verdicts need a dozen sentences to mean anything
        flat = rh["cv"] < t["sentence_cv_min"] or rh["share_within3_of_median"] > t["share_within3_max"] or rh["longest_flat_run"] > t["flat_run_max"]
        scorecard["rhythm"] = {"cv": rh["cv"], "cv_min": t["sentence_cv_min"], "share_within3": rh["share_within3_of_median"],
                               "share_within3_max": t["share_within3_max"], "longest_flat_run": rh["longest_flat_run"],
                               "flat_run_max": t["flat_run_max"], "status": "FLAT" if flat else "ok"}
    tidy = scorecard["causal_per_1000"] >= 6 and scorecard["discontinuity_per_1000"] <= 3
    scorecard["tidy_chain_status"] = "TIDY" if tidy else "ok"

    return {
        "words": n_words, "sentences": len(sents), "paragraphs": len(paras),
        "scorecard": scorecard, "rhythm": rh, "thematic_unity_candidates": unity,
        "gene_like_tokens": genes, "hits": [asdict(h) for h in hits],
        "causal_hits": [asdict(h) for h in causal], "triad_hits": [asdict(h) for h in triads],
        "targets": t,
    }


# ---------------------------------------------------------------------------
# Fingerprint: the measurable side of a voice
# ---------------------------------------------------------------------------

OPENER_WATCH = ["however", "additionally", "furthermore", "moreover", "interestingly", "importantly", "notably",
                "together", "thus", "therefore", "here", "to", "in", "because", "although", "while", "since",
                "this", "these", "we", "our", "using", "finally", "first", "second", "collectively", "overall"]
HEDGES = _rx(r"\b(?:may|might|could|likely|unlikely|potentially|possibly|perhaps|appears? to|seems? to|presumably)\b")
PASSIVE = _rx(r"\b(?:is|are|was|were|be|been|being)\s+(?:\w+ly\s+)?\w+(?:ed|en)\b")


def fingerprint(text: str) -> dict:
    paras, sents = segment(text)
    n_words = sum(s.n_words for s in sents)
    body = strip_citations(" ".join(s.text for s in sents))
    all_words = [w for s in sents for w in words(s.text)]
    openers = Counter()
    for s in sents:
        ws = words(s.text)
        if ws:
            openers[ws[0].lower()] += 1
    para_sents = Counter(s.para for s in sents)

    def rate(rx: str | re.Pattern, flags=re.I) -> float:
        pat = rx if isinstance(rx, re.Pattern) else re.compile(rx, flags)
        return per(len(pat.findall(body)), n_words)

    return {
        "words": n_words, "sentences": len(sents), "paragraphs": len(paras),
        "sentence_length": rhythm([s.n_words for s in sents if s.n_words > 0]),
        "sentences_per_paragraph": {"mean": round(statistics.mean(para_sents.values()), 1) if para_sents else 0,
                                    "median": statistics.median(para_sents.values()) if para_sents else 0},
        "mean_word_length": round(statistics.mean(len(w) for w in all_words), 2) if all_words else 0,
        "per_1000_words": {
            "rather than": rate(r"\brather than\b"),
            "not X but Y / not just": rate(REFRAMES["not X but Y"]) + rate(REFRAMES["not just/only/merely/simply"]),
            "semicolons": rate(r";"), "colons": rate(r":(?!\d)"), "parentheses": rate(r"\("),
            "commas": rate(r","), "em dashes": rate(EM_DASH),
            "however": rate(r"\bhowever\b"), "although/though": rate(r"\b(?:although|though)\b"),
            "but": rate(r"\bbut\b"), "thus/therefore/hence": rate(r"\b(?:thus|therefore|hence)\b"),
            "we": rate(r"\bwe\b"), "our": rate(r"\bour\b"), "I/my": rate(r"\b(?:I|my)\b", 0),
            "which": rate(r"\bwhich\b"), "that": rate(r"\bthat\b"),
            "hedges (may/might/could/likely...)": rate(HEDGES), "passive (approx.)": rate(PASSIVE),
            "contractions": rate(r"\b\w+(?:'|’)(?:t|re|ve|ll|d|m)\b|\b(?:it|that|there|here|what|who|he|she|let)(?:'|’)s\b"),
            "numerals": rate(r"\b\d+(?:\.\d+)?%?"),
            "suggest": rate(LADDER[1][1]), "indicate": rate(LADDER[2][1]), "show/reveal": rate(LADDER[3][1]),
            "demonstrate": rate(LADDER[4][1]), "confirm": rate(LADDER[5][1]),
            "jake banned words": round(sum(rate(rx) for rx in JAKE_BANNED.values()), 2),
        },
        "sentence_openers_top": openers.most_common(12),
        "watched_openers_per_100_sentences": {w: round(openers[w] * 100 / len(sents), 1) for w in OPENER_WATCH if openers[w]} if sents else {},
    }


# ---------------------------------------------------------------------------
# Profile I/O
# ---------------------------------------------------------------------------

_TARGETS_BLOCK = re.compile(r"```json\s+voice-targets\s*\n(.*?)```", re.S)
_BASELINE_BLOCK = re.compile(r"```json\s+voice-baseline\s*\n(.*?)```", re.S)


def load_profile_blocks(path: str) -> tuple[dict, dict]:
    """Return (targets, baseline) parsed from a voice-profile.md file."""
    try:
        text = open(path, encoding="utf-8").read()
    except OSError:
        return {}, {}
    targets, baseline = {}, {}
    m = _TARGETS_BLOCK.search(text)
    if m:
        targets = json.loads(m.group(1))
    m = _BASELINE_BLOCK.search(text)
    if m:
        baseline = json.loads(m.group(1))
    return targets, baseline


def read_text(path: str) -> str:
    import sys

    if path == "-":
        return sys.stdin.read()
    if path.lower().endswith(".docx"):
        return docx_text(path)
    with open(path, encoding="utf-8-sig", errors="replace") as fh:
        return fh.read()


def docx_text(path: str) -> str:
    """Paragraph text from a .docx using only the standard library."""
    import zipfile
    from xml.etree import ElementTree as ET

    ns = {"w": "http://schemas.openxmlformats.org/wordprocessingml/2006/main"}
    with zipfile.ZipFile(path) as z:
        root = ET.fromstring(z.read("word/document.xml"))
    out = []
    for p in root.iter(f"{{{ns['w']}}}p"):
        style = p.find("w:pPr/w:pStyle", ns)
        texts = "".join(t.text or "" for t in p.iter(f"{{{ns['w']}}}t"))
        if style is not None and style.get(f"{{{ns['w']}}}val", "").lower().startswith("heading"):
            texts = "# " + texts
        out.append(texts)
    return "\n\n".join(out)
