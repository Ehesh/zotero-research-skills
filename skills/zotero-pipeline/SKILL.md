---
name: zotero-pipeline
description: Run the source-to-evidence chain in stages, each in its own context: search for sources, file them into one Zotero collection, highlight every PDF against a stated claim, and pull the evidence back into a table. Use when the user asks to run the research pipeline end to end, gather evidence at scale, or refresh a chapter's evidence from a collection.
---

# zotero-pipeline

Four stages, four contexts. The **main agent orchestrates and is the only one that sees the whole
run**. Stage agents get a narrow job and a small input, and return a short report.

This skill does not replace `zotero-refs` or `zotero-evidence`; it calls them in order with the
right context boundaries. Read them if a stage misbehaves.

## Inputs

Three things, and the third is not optional:

| input | what it is | who uses it |
| --- | --- | --- |
| `TOPIC` | what to search for, as keywords | stage 1 only |
| `COLLECTION` | Zotero collection name or key | stages 1–4 |
| `CLAIM` | the sentence the evidence has to support | stage 3 only |

`CLAIM` is one or two sentences, written down before anything runs. Without it stage 3 produces
correct-but-useless highlights: marks on true sentences that establish nothing in particular. If the
user has not stated a claim, ask once, then stop. Do not infer it from the topic.

Write it to `<project>/claim.md` so a later session can resume:

```bash
printf '%s\n' "$CLAIM" > claim.md
```

## Why the stages are separate

**Context poisoning.** After stage 1 the searcher's context is full of rejected candidates and
near-miss titles. Hand that to a reader and it reads defensively, remembering which papers it
already judged marginal. A reader with the claim and one item reads for evidence.

**Resumability.** `--on-existing skip` makes stage 3 idempotent, so a failure costs one item, not the
run. `--if-exists file` does the same for stage 2. Every stage can be re-entered alone.

**Cost.** Stage 3 is the expensive one. Bounding it by item means you can stop, inspect, and resume.

## Stage table

| stage | who | input | output |
| --- | --- | --- | --- |
| 1 search | subagent, fresh | `TOPIC` | identifiers, one per work |
| 2 file | main agent | identifiers | items in `COLLECTION`, ledger appended |
| 3 read | one subagent per item, parallel | item key + `CLAIM` | highlights written, 1-line report each |
| 4 pull back | main agent | `COLLECTION` | `evidence.md` |

## Stage 1 — search

Spin one subagent. It gets `TOPIC` and a result ceiling — nothing about the project, the thesis, or
why any of it matters.

> Find up to N published works about: `TOPIC`.
> Return one line per work: the identifier, the year, the title, and one clause on why it is
> relevant. Prefer a DOI; if a work has no DOI use its ISBN; if it is a web resource use its URL.
> **One identifier per work** — never list the same work twice under different identifiers.
> Do not write to Zotero. Do not summarise the field. Return only the list.

Everything it returns is a candidate, not a fact. Stage 2 verifies.

## Stage 2 — file

Main agent, following `zotero-refs` for collection resolution and ledger rules. The ladder picks
**exactly one** identifier per work, in this order, and stops at the first that resolves:

1. **DOI** → `zotero-cli --json add doi "$DOI" -c "$COLLECTION" --create-collections --if-exists file`
2. **ISBN** → `zotero-cli --json add isbn "$ISBN" -c "$COLLECTION" --create-collections`
3. **URL** → `zotero-cli --json add url "$URL" -c "$COLLECTION" --create-collections`
4. **nothing** → title search; if found, `collections manage --item-keys … --add-to`; if not, the
   BibTeX the searcher supplied, clearly labelled as unresolved metadata.

Never file a work twice. The ledger is the dedupe: `<project>/.zotero-dois.txt`, one typed line per
work (`doi:…`, `isbn:…`, `url:…`), append-only, re-read with `sort -u`.

A web resource whose item already carries a `url` needs **no PDF** — it is complete. Do not chase one.

## Stage 3 — read and highlight

One subagent per item, in parallel, capped (see Scaling). Each gets the item key, the claim, and its
own item only.

> Item `<KEY>` in collection `<COLLECTION>`.
> Claim this evidence must support: «`CLAIM`»
> Read the PDF with `zotero-cli read`. Annotate only passages that bear on the claim, following the
> `zotero-evidence` skill: quotes copied from `read` output, a plan file, `annotations batch
> --dry-run` until `failed: 0`, then write with `--on-existing skip`.
> Return three lines and nothing else: `item`, `annotations` (count), `status`
> (`written` | `no-pdf` | `no-relevant-passage` | `failed: <reason>`).
> Do not paste the article text back.

Rules that keep this honest:

- **No claim, no stage 3.** See above.
- **No PDF → skip and report** `no-pdf`. Do not search the web for one; that is a separate decision.
- **Books are big.** For a work over ~50 pages, use `--find "<term>"` to locate candidate pages, read
  a window around each hit, and never read the whole file into context.
- **Book sections.** If the section item's attachment is the whole book, slice it first — see below —
  otherwise every page number you record is off by the front matter.
- **A passing dry run is not a passing write.** Re-probe the API immediately before writing
  (`curl -sf http://127.0.0.1:23119/connector/ping`); `Connection refused` means Zotero is closed.
- **Fewer, sharper marks.** Three passages that carry the claim beat twelve that circle it. An
  honest `no-relevant-passage` is a real result.

## Book sections

Zotero has no "extract pages" feature, and it does not need one — but the arrangement matters:

- the **book** item holds the full book PDF;
- the **bookSection** item holds only the printed range, with `/PageLabels` set so page 1 of the file
  reads as the printed folio (186, not 1);
- the section's `pages` field carries the printed range, which is what citations use.

`scripts/zotero-slice` does the second and third steps:

```bash
zotero-slice 6GLWI2GE --source book.pdf --toc "Typometrical" --apply
zotero-slice --relabel QSS3BA2C --printed-start 186 --apply   # already attached
```

`--toc` finds the chapter in the book's own outline and cuts to the next entry at the same level; the
printed folio comes from the pages' running head and agrees across the whole range, so there is
nothing to work out by hand. Front matter before the numbering starts is absorbed automatically, and
when the vote is thin or contested the script refuses and asks for `--printed-start` instead of
guessing. It runs under whichever python is present and only provisions `pymupdf` through `uv` when
the import fails, so a machine that already has `pymupdf` gets no second copy.

Without labels every downstream number lies: the reader says page 3, the annotation says page 3, the
evidence table says page 3, and the citation needs 188. Zotero's reader prefers the PDF's label
(`pageLabel ?? pageIndex + 1`), and `zotero-cli` reads the same labels, so one object fixes all
three. If a section PDF has no labels and you cannot re-cut it, `--relabel` labels it in place.

## Stage 4 — pull back

Main agent, per `zotero-evidence`:

```bash
zotero-cli --json synthesize --collection "$COLLECTION" --format json
```

Write `<project>/evidence.md` as `| item | page | quote | statement | source |`, one row per
annotation, deduplicated by `annotation_key`, plus `evidence.jsonl`. Scope is collection membership,
so the user's own highlights come along. A row with no comment is quotable but establishes nothing.

Report `papers`, `highlights`, and the count of rows with a comment — that last number is the only
one that measures whether stage 3 did its job.

## Scaling

- **Stage 1:** one agent. Two searches are two runs.
- **Stage 3:** 4–6 readers in parallel, one item each. More than that and Zotero's local API starts
  refusing connections.
- **Long works:** split by page range into disjoint readers (`--start-page/--end-page`), then merge;
  never two readers on overlapping pages (duplicate annotations).
- **Failure isolation:** a reader that fails is reported, not retried in the same run. Re-run it
  alone later — the write is idempotent.
- **Cost:** each reader's context is its own item plus the claim. If a reader needs more than that,
  the claim is too vague.

## Report

End with a table of `item | identifier used | status | annotations`, then the collection key, the
ledger path, and the `evidence.md` path. Name every item that failed and why. Never report a stage as
successful because a command exited 0 — report the artifact.
