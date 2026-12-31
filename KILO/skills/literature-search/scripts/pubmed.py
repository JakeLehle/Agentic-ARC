#!/usr/bin/env python3
"""Search PubMed and fetch abstracts, with a search log that can be repeated.

  pubmed.py search "QUERY" [-n 20] [--sort relevance|date] [--out refs.jsonl] [--log search_log.md]
  pubmed.py get PMID [PMID ...] [--out refs.jsonl]

search prints one line per paper, get prints the abstracts. --out appends the full
records as JSON lines and skips PMIDs already in the file. --log appends one table
row per search. NCBI allows 3 requests a second; with NCBI_API_KEY set, 10.
Standard library only, Python 3.6+.
"""
import argparse
import datetime
import json
import os
import re
import sys
import time
import urllib.error
import urllib.parse
import urllib.request
import xml.etree.ElementTree as ET

BASE = os.environ.get("PUBMED_BASE", "https://eutils.ncbi.nlm.nih.gov/entrez/eutils")
BATCH = 200


def call(tool, **params):
    """POST to one E-utility; retry when NCBI is busy or rate-limits."""
    params.update(db="pubmed", tool="pubmed-search-script")
    for name, key in (("api_key", "NCBI_API_KEY"), ("email", "NCBI_EMAIL")):
        if os.environ.get(key):
            params[name] = os.environ[key]
    data = urllib.parse.urlencode(params).encode()
    for attempt in range(4):
        time.sleep(0.11 if "api_key" in params else 0.35)
        try:
            with urllib.request.urlopen(BASE + "/" + tool + ".fcgi", data, timeout=60) as r:
                return r.read()
        except urllib.error.HTTPError as e:
            if e.code != 429 and e.code < 500 or attempt == 3:
                sys.exit("NCBI refused the request: HTTP %d" % e.code)
        except (urllib.error.URLError, OSError) as e:
            if attempt == 3:
                sys.exit("cannot reach NCBI: %s" % getattr(e, "reason", e))
        time.sleep(2 ** attempt)


def text(node, path):
    """All text under the first match, markup such as <i> flattened."""
    found = node.find(path)
    return "" if found is None else " ".join("".join(found.itertext()).split())


def parse(xml):
    for art in ET.fromstring(xml).findall("PubmedArticle"):
        cit = art.find("MedlineCitation")
        a = cit.find("Article")
        authors = [
            text(p, "CollectiveName") or (text(p, "LastName") + " " + text(p, "Initials")).strip()
            for p in a.findall("AuthorList/Author")
        ]
        abstract = []
        for part in a.findall("Abstract/AbstractText"):
            label = part.get("Label")
            body = " ".join("".join(part.itertext()).split())
            abstract.append(label + ": " + body if label else body)
        doi = ""
        for i in art.findall("PubmedData/ArticleIdList/ArticleId"):
            if i.get("IdType") == "doi":
                doi = (i.text or "").strip()
        year = text(a, "Journal/JournalIssue/PubDate/Year")
        if not year:
            m = re.search(r"\d{4}", text(a, "Journal/JournalIssue/PubDate/MedlineDate"))
            year = m.group(0) if m else ""
        types = [" ".join("".join(t.itertext()).split()) for t in a.findall("PublicationTypeList/PublicationType")]
        yield {
            "pmid": text(cit, "PMID"), "doi": doi, "year": year,
            "journal": text(a, "Journal/ISOAbbreviation") or text(a, "Journal/Title"),
            "title": text(a, "ArticleTitle"), "authors": authors, "types": types,
            "retracted": "Retracted Publication" in types, "abstract": "\n".join(abstract),
        }


def fetch(pmids):
    records = {}
    for i in range(0, len(pmids), BATCH):
        for r in parse(call("efetch", id=",".join(pmids[i:i + BATCH]), retmode="xml")):
            records[r["pmid"]] = r
    missing = [p for p in pmids if p not in records]
    if missing:
        print("no article record for PMID: " + ", ".join(missing), file=sys.stderr)
    return [records[p] for p in pmids if p in records]


def save(records, path):
    seen = set()
    if os.path.exists(path):
        with open(path, encoding="utf-8") as f:
            seen = {json.loads(line)["pmid"] for line in f if line.strip()}
    new = [r for r in records if r["pmid"] not in seen]
    with open(path, "a", encoding="utf-8") as f:
        for r in new:
            f.write(json.dumps(r, ensure_ascii=False) + "\n")
    print("%s: %d added, %d already there" % (path, len(new), len(records) - len(new)))


def line(r):
    first = r["authors"][0] if r["authors"] else "no author"
    kind = [t for t in r["types"] if t in ("Review", "Systematic Review", "Meta-Analysis", "Preprint",
                                           "Randomized Controlled Trial", "Clinical Trial")]
    return "%s  %s  %s%s, %s. %s%s" % (
        r["pmid"], r["year"], "[RETRACTED] " if r["retracted"] else "", first, r["journal"], r["title"],
        "  (" + ", ".join(kind) + ")" if kind else "")


def search(args):
    res = json.loads(call("esearch", term=args.query, retmode="json", retmax=args.n,
                          sort="pub_date" if args.sort == "date" else "relevance").decode())["esearchresult"]
    if "ERROR" in res or "count" not in res:
        sys.exit("NCBI rejected the query: %s" % res.get("ERROR", "no count returned"))
    ids = res.get("idlist", [])
    print("%s papers match; showing %d, sorted by %s" % (res["count"], len(ids), args.sort))
    print("PubMed read the query as: " + res.get("querytranslation", "?"))
    ignored = [w for v in res.get("errorlist", {}).values() for w in v]
    if ignored:
        print("NOT FOUND and ignored by PubMed: " + "; ".join(ignored))
    records = fetch(ids) if ids else []
    for r in records:
        print(line(r))
    if args.out and records:
        save(records, args.out)
    if args.log:
        new = not os.path.exists(args.log)
        with open(args.log, "a", encoding="utf-8") as f:
            if new:
                f.write("| Database | Date | Query | Matches | Fetched | Sort |\n| --- | --- | --- | ---: | ---: | --- |\n")
            f.write("| PubMed | %s | `%s` | %s | %d | %s |\n" % (
                datetime.date.today(), args.query.replace("|", "\\|"), res["count"], len(records), args.sort))


def get(args):
    bad = [p for p in args.pmid if not p.isdigit()]
    if bad:
        sys.exit("not a PMID: " + ", ".join(bad))
    records = fetch(args.pmid)
    for r in records:
        print("\n%s\nAuthors: %s\nTypes: %s\nDOI: %s\n%s" % (
            line(r), ", ".join(r["authors"][:10]) + (", ..." if len(r["authors"]) > 10 else ""),
            ", ".join(r["types"]), r["doi"] or "none", r["abstract"] or "(no abstract in PubMed)"))
    if args.out and records:
        save(records, args.out)
    if len(records) < len(args.pmid):
        sys.exit(1)


def main():
    p = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    sub = p.add_subparsers(dest="cmd")
    sub.required = True
    s = sub.add_parser("search")
    s.add_argument("query")
    s.add_argument("-n", type=int, default=20, help="papers to fetch, 1-1000 (default 20)")
    s.add_argument("--sort", choices=("relevance", "date"), default="relevance")
    s.add_argument("--out")
    s.add_argument("--log")
    s.set_defaults(run=search)
    g = sub.add_parser("get")
    g.add_argument("pmid", nargs="+")
    g.add_argument("--out")
    g.set_defaults(run=get)
    args = p.parse_args()
    if args.cmd == "search" and not 1 <= args.n <= 1000:
        p.error("-n must be between 1 and 1000")
    args.run(args)


if __name__ == "__main__":
    main()
