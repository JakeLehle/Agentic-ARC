---
name: gget
description: Quick gene and sequence lookups with gget - Ensembl IDs, gene information, sequences, reference genome links, small BLAST runs, enrichment, tissue expression, drug targets. Use for a handful of genes or sequences, not for whole datasets.
---

# gget

One tool for small lookups in Ensembl, UniProt, NCBI BLAST, Enrichr, ARCHS4 and OpenTargets.
For thousands of genes use an annotation file (GTF, BioMart) or a pipeline rule instead.

## Env

Its own env, never `base` or `agentic-arc`. PyPI has the current version; bioconda's is older and
pins an old OpenMM. Checked with gget 0.30.9, which needs Python 3.12+. Creating an env follows `conda-envs`:

```yaml
name: gget
channels: [conda-forge]
dependencies:
  - python=3.12
  - pip
  - pip:
      - gget[search]==0.30.9
```

`gget search` needs the `[search]` extra; `gget cellxgene` needs `[cellxgene]`.

## Commands

```bash
gget search -s human brca1 -l 10 -o search.json           # words -> Ensembl IDs
gget info ENSG00000012048 -o info.json                    # gene, transcript or protein details
gget seq ENSG00000012048 -o gene.fa                       # nucleotides; --translate for protein
gget ref -w gtf,dna homo_sapiens -r 112 -o ref.json       # download links for one Ensembl release
gget blast -p blastp -db swissprot -l 10 -o blast.json SEQUENCE
gget enrichr -db GO_Biological_Process_2023 -s human -o go.json GENE1 GENE2 GENE3
gget archs4 -w tissue -s human -o tissue.json BRCA1
gget opentargets -r drugs -l 20 -o drugs.json ENSG00000012048
```

`gget <command> --help` is the authority: options change between versions.

## Rules

- State the species, and pin the Ensembl release (`-r`) in anything that has to be repeated. The
  databases change, so the same command can give another answer next month.
- Gene symbols are ambiguous. Show the Ensembl ID you picked, and why, when `search` returns several.
- For `enrichr`, say which background was used. The default is Enrichr's own; for an expression experiment,
  pass the genes that were detected (`-bkg_l`, human and mouse only).
- Always use `-o`, and log the date, `gget --version`, the full command and the output file next to it.
- These are public web services. Keep it to a few requests at a time, no loops over a gene list. Never send
  unpublished sequences to BLAST or Enrichr without asking the user first.
- An empty result can mean a typo, the wrong species, or the service being down. Check before
  reporting "none found".
