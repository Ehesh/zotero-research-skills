---
name: zotero-evidence
description: Mark the passages in a filed PDF that establish a project's claims, as Zotero highlights with evidence comments, after proving every quote locates. Use when the user asks to annotate, highlight, or extract evidence from papers already in Zotero.
---

# zotero-evidence

Turn a filed PDF into a set of Zotero highlights whose comments say what each passage establishes.
The reading is done by you (or a delegated subagent); no Zotero AI plugin is used or installed.

Every quote comes from `zotero-cli read` output. Every write passes a dry run first.

## When to run

Run only when the user explicitly asks to annotate, highlight, or pull evidence out of papers already
in Zotero. Filing references into a collection is `zotero-refs`, not this skill. Never annotate
silently during a writing task; evidence for a draft is requested, not assumed.

## Preflight

1. `command -v zotero-cli` — if it prints nothing, report that `zotero-mcp-server` is not on PATH and
   stop. Never check with `zotero-cli --version` (exit 2, unrecognized argument) or `-v` (verbose, not
   a version).
2. `zotero-cli --json collections search ""` — Zotero must be running (local API on
   `127.0.0.1:23119`). If it fails, ask the user to open Zotero and stop.

   This command reads the local database directly, so it can succeed while Zotero is closed and
   every write is doomed. Probe the API itself:

   ```bash
   curl -sf -o /dev/null http://127.0.0.1:23119/connector/ping || echo "ZOTERO NOT RUNNING"
   ```

   If it fails, open Zotero (`flatpak run org.zotero.Zotero` on this machine), wait for the ping to
   return 200, and only then continue. Reads (`read`, `synthesize`, `annotations list`) work without
   Zotero; writes do not, and they fail with `No attachment found with key: … (Connection refused)`.
3. Project marker test, same rule as `zotero-refs`:

   ```bash
   has_marker() { [ -f AGENTS.md ] || [ -f refs.bib ] || [ -f .zotero-dois.txt ] || compgen -G '*.qmd' >/dev/null; }
   ```

   If false, ask which project this is instead of guessing — but when the user has already named the
   project or collection in the request, that name satisfies the check; do not ask again.

4. Confirm local write authorization was granted once for this machine — Zotero writes fail without it:

   ```bash
   jq -e '.local_api.key' ~/.config/zotero-mcp/config.json >/dev/null || [ -n "${ZOTERO_LOCAL_API_KEY:-}" ]
   ```

   If this fails, tell the user to run `zotero-mcp authorize-local` once with Zotero open, report the
   setup error verbatim, and stop before any write — the dry run is safe, the write is not. End with
   "no annotations were written." Never claim partial success.

Report the observed error verbatim when a check fails; do not paraphrase it.

## Pick the item and attachment

Resolve the collection, then every item in it, then the PDF child of each item:

```bash
zotero-cli --json collections search "$COLLNAME"    # key -> $COLLECTION (see zotero-refs)
zotero-cli --json get collection-items "$COLLECTION" | python3 -c '
import json,sys
print("\n".join(i["key"] for i in json.load(sys.stdin)["data"].get("items",[])))'
zotero-cli --json get children "$ITEM_KEY" | python3 -c '
import json,sys
for i in json.load(sys.stdin)["data"]["items"]:
    if i.get("contentType")=="application/pdf": print(i["key"])'
```

An item with no PDF child cannot be annotated: report it and move on. Keep the item key and the
attachment key for every later command — they are passed separately (`--attachment-key`,
`--item-key`).

## Read before you quote

Read the pages you intend to annotate, and copy quote text from that output character for character:

```bash
zotero-cli --json read "$ITEM_KEY" --start-page 5 --end-page 8
zotero-cli --json read "$ITEM_KEY" --find "a distinctive phrase"
```

Never quote from memory of the paper, from the abstract, or from a Docling conversion. Docling may
explain a hard page, but its text is never the text of a highlight. For a scanned page that yields
nothing readable, use `--format image` and look at it.

Extraction and the batch matcher do not always agree on spacing: a header that `read` printed as
`AG RAMMAR OF S ABANÊ` was located from that quote and echoed back in `matched_text` as
`A G R A M M A R O F S A B A N Ê`. Keep the quote as `read` printed it — the matcher normalizes
whitespace. Use `matched_text` to confirm the page and the wording, never as a new source of text.

## Plan the annotations
Write a plan file — `<project>/zotero-evidence-plan.jsonl` by default, any path for a trial run.
One object per line, with `page`, `text`, `comment`, and `tags`:

```json
{"page": 12, "text": "exact quote from read", "comment": "establishes that X", "tags": ["project:ethnomusicology", "evidence"]}
```

- `comment` is 1–3 sentences on what the passage establishes. No claim IDs (`C1`, `E3`): claims do
  not exist yet at annotation time.
- `tags` always include `project:<collection-name>` and `evidence`; P4 scopes by those tags.
- One highlight per claim. A passage that supports nothing gets no line.
- Leave `color` out unless the user asked for one.

## Gate with a dry run

```bash
zotero-cli --json annotations batch --attachment-key "$ATTACHMENT_KEY" --file zotero-evidence-plan.jsonl --dry-run
```

Proceed only when `failed` is `0`. The result lists each line's `page_found` and `matched_text`;
check that `matched_text` is the passage you meant, not a shorter accidental match.

For a failure, read `candidates[]` (`page`, `best_match`, `score`), re-read that page, and replace the
quote with the PDF's exact wording. If no candidate is convincingly similar, drop the line and say
which point loses its evidence. Never approximate a quote to make the dry run pass.

`--render DIR` draws the plan on page PNGs when a highlight's position matters (figures, tables,
dense two-column pages).

A passing dry run does **not** prove the write will succeed: it matches text against the file, so it
stays green while Zotero is closed. Re-probe the API ping above immediately before writing, and treat
`Connection refused` in a write result as "Zotero is not running", not as a bad quote.

## Report

Write only after the gate passes:

```bash
zotero-cli --json annotations batch --attachment-key "$ATTACHMENT_KEY" --file zotero-evidence-plan.jsonl --on-existing skip
```

`--on-existing skip` protects annotations that already exist, including the user's own.

Then count before and after, because the batch counters are not add counts:

```bash
count_tag() {
  zotero-cli --json annotations list --item-key "$ITEM_KEY" --format json | PROJECT="$PROJECT" python3 -c '
import json, os, sys
rows = json.load(sys.stdin)["data"]
tag = "project:" + os.environ["PROJECT"]
print(sum(1 for r in rows if tag in r.get("tags", [])))'
}
BEFORE=$(count_tag); # run the write; AFTER=$(count_tag)
```

`added` is `AFTER - BEFORE`. On a re-run the command reported `succeeded: 2, skipped: 2` while
creating nothing: `succeeded` counts lines that located, `skipped` counts lines already present.

Report per item: annotations added (the delta), skipped, failed, and the keys the write returned. If
the gate never reached `failed: 0`, report "no annotations written for <item>" plus the failing
quotes. Never report a write that did not happen.

## Pull evidence back

Scope evidence by **collection membership**, not by the `project:` tag: the user's own reader
highlights carry no tag and must be pulled in too.

```bash
zotero-cli --json synthesize --collection "$COLLECTION" --format json     # whole project
zotero-cli --json annotations list --item-key "$ITEM_KEY" --format json   # one paper
```

Build `<project>/evidence.md` — `| item | page | quote | statement | source |`, deduplicated by
`annotation_key`:

```bash
zotero-cli --json synthesize --collection "$COLLECTION" --format json | python3 -c '
import json, sys
d = json.load(sys.stdin)["data"]
seen = {}
for p in d["papers"]:
    for h in p["highlights"]:
        seen.setdefault(h["annotation_key"], h)
for h in seen.values():
    print("\t".join([h["item_key"], str(h["page"]),
                     (h.get("text") or "").replace("\t", " "),
                     (h.get("comment") or "(none)").replace("\t", " "),
                     h["source"]]))'
```

`comment` is the statement; a bare highlight with no comment renders `(none)`. `source` is advisory
only: the same annotation reads `zotero` through `synthesize` and `better_bibtex` through
`annotations list`, so never filter or branch on it.

`page` is the PDF's page **label** when it has one, otherwise the page number. A PDF cut out of a
book must carry `/PageLabels` or the page column will say 3 where the source says 188 — fix it with
`zotero-slice --relabel <attachment> --printed-start <folio>` and re-write the annotations, because
existing ones keep the label they were created with.

Writer rule: a draft may cite only rows in `evidence.md`. A claim with no row is deleted, or the
paper is annotated first. A row with `statement: (none)` may be quoted but carries no claim. This
section writes nothing to Zotero.
