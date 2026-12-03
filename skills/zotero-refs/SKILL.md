---
name: zotero-refs
description: File a research project's verified sources into the matching Zotero collection, one identifier per work (DOI, ISBN, URL, title, or BibTeX), reusing existing items instead of duplicating them. Use when the user asks to file, save, sync, or push references, DOIs or books into Zotero, or accepts one offer to file sources at the end of an academic-research-skills (ARS) run.
---

# zotero-refs

File the verified references a project already cites into a Zotero collection named after the
project. Every write goes through `zotero-cli` (zotero-mcp-server) to Zotero's local API.

This skill never edits, forks, or hooks academic-research-skills (ARS). It reads what the project
already produced; an ARS update cannot break it because nothing is installed into ARS.

## When to run

Run only when one of these holds:

- The user explicitly asks to file, save, sync, or push references or DOIs into Zotero.
- An ARS run has finished verifying sources and the user accepts a single offer to file them.

Never file silently. A writing task alone is not a trigger. If neither condition holds, do nothing.

## Preflight

Run these checks in order and stop at the first failure, reporting it.

1. `command -v zotero-cli` — if it prints nothing, report that `zotero-mcp-server` is not on PATH and
   stop. Never check with `zotero-cli --version` (exit 2, unrecognized argument) or `-v` (verbose, not
   a version).
2. `zotero-cli collections search ""` — Zotero must be running with its local API on
   `127.0.0.1:23119`. If Zotero is closed, ask the user to open it and stop.
3. Confirm the project directory is a research project:

   ```bash
   has_marker() { [ -f AGENTS.md ] || [ -f refs.bib ] || [ -f .zotero-dois.txt ] || compgen -G '*.qmd' >/dev/null; }
   ```

   If `has_marker` is false, print `REFUSE: not a research project directory` and stop. Never test
   this with `ls` on a list of names — `ls` fails when any one operand is missing. A directory name
   alone (`Research`, `~`, `Documents`) must never become a collection name.
4. Confirm local write authorization was granted once for this machine — run the gate, do not assume it:

   ```bash
   jq -e '.local_api.key' ~/.config/zotero-mcp/config.json >/dev/null || [ -n "${ZOTERO_LOCAL_API_KEY:-}" ]
   ```

   If it fails, tell the user to run `zotero-mcp authorize-local` once with Zotero open, report the
   setup error verbatim, and stop before any write: "no items filed." Never claim partial success.

Before the first write, state the project path and the collection name you intend to use.

## Which collection

Resolution order: a `Target collection: <name>` line in `./AGENTS.md`, else the project directory
name. The directory-name fallback is accepted only when the directory holds a project marker
(`AGENTS.md`, `*.qmd`, `refs.bib`, `.zotero-dois.txt`); otherwise ask the user for the name, and
offer to record it as a `Target collection:` line, instead of proceeding.

```bash
COLLNAME=$(sed -nE 's/^[[:space:]]*Target collection:[[:space:]]*(.+[^[:space:]])[[:space:]]*$/\1/p' AGENTS.md 2>/dev/null | head -1)
[ -n "$COLLNAME" ] || COLLNAME="$(basename "$PWD")"
coll_key() {
  zotero-cli --json collections search "$1" | COLL="$1" python3 -c '
import json, os, re, sys
text = json.load(sys.stdin)["data"]["text"]
name = os.environ["COLL"].lower()
hits = [m.group(2) for m in re.finditer(r"^## \d+\. (.+)$\n\*\*Key:\*\* `([A-Z0-9]+)`", text, re.M)
        if m.group(1).strip().lower() == name]
print("\n".join(hits))
'
}
COLLECTION="$(coll_key "$COLLNAME")"
n=$(printf '%s\n' "$COLLECTION" | grep -c .)
if [ "$n" -eq 0 ]; then
  zotero-cli collections create "$COLLNAME"
  COLLECTION="$(coll_key "$COLLNAME")"
elif [ "$n" -gt 1 ]; then
  echo "REFUSE: several collections match '$COLLNAME'; ask which to use"; exit 1
fi
[ -n "$COLLECTION" ] || { echo "REFUSE: collection resolution failed"; exit 1; }
```

Match on `.name`, never on a key guessed from the name. Reuse an existing collection whatever its
casing (`Dataset` and `dataset` are one collection) rather than creating a second. If the lookup
finds more than one match, stop and ask which to use.

## Which identifier

**Exactly one identifier per work.** Take the first that resolves, then stop: trying a second one for
the same work is how libraries grow duplicates.

| order | identifier | command |
| --- | --- | --- |
| 1 | DOI | `add doi "$DOI" -c "$COLLECTION" --create-collections --if-exists file` |
| 2 | ISBN | `add isbn "$ISBN" -c "$COLLECTION" --create-collections` |
| 3 | URL | `add url "$URL" -c "$COLLECTION" --create-collections` |
| 4 | title | `search "$TITLE"` → `collections manage --item-keys KEY --add-to "$COLLECTION"` |
| 5 | BibTeX | `add bibtex --bibtex - -c "$COLLECTION" --create-collections` |

- **DOI** is the strong key. Only DOIs that ARS reported as verified, or that a Crossref lookup
  confirmed, are filed. Never construct a DOI from a title, and never retry a failed DOI with a
  guessed variant — fall through to the next identifier and say so.
- **ISBN** is for books. A book *section* has no ISBN of its own; the parent volume's ISBN gets you
  the whole book, which is not the same artifact as the chapter you want — say that plainly instead
  of attaching a 400-page volume as if it were pages 61–93.
- **URL** is for web resources (reference works, datasets, software, WALS-style online grammars).
  Such an item is **complete without a PDF**: never chase one, and never treat "no attachment" as a
  gap for an item that already carries a `url`.
- **Title search** is the fallback when the work was filed before by another tool. If several items
  match, show the candidates and let the user choose.
- **BibTeX** is the last resort. Say plainly that the record came from supplied metadata, not from a
  resolver.

No identifier is ever invented from a title.

Normalize DOI candidates through this pipeline; it is the only accepted input form downstream.

```bash
sed -E 's#^[[:space:]]+##; s#^[[:space:]]*[Dd][Oo][Ii]:[[:space:]]*##; s#^https?://(dx\.)?doi\.org/##I; s#[[:space:]]+$##; s#[\.,;:]+$##' \
  | tr 'A-Z' 'a-z' | grep -v '^$' | sort -u
```

Normalize ISBNs by dropping hyphens and spaces; keep `X`. Normalize URLs to scheme + host + path,
without tracking parameters.

## Sync

The ledger `<project>/.zotero-dois.txt` is append-only and is the dedupe. One identifier per line,
duplicates expected, re-read with `sort -u` so a later session resumes instead of refiling.

Line format — **DOI lines stay bare**, so ledgers written by earlier versions keep working:

```
10.1515/lingty-2019-0025        # doi
no-oa 10.1515/lingty-2019-0025  # doi, no open-access PDF (see below)
isbn:9780262070201              # isbn
url:https://wals.info/chapter/81
```

For each work:

```bash
LINE="$IDENTIFIER"                       # bare for DOI, prefixed for isbn:/url:
if [ -f .zotero-dois.txt ] && { grep -qxF "$LINE" .zotero-dois.txt || grep -qxF "no-oa $LINE" .zotero-dois.txt; }; then
  continue                      # filed by an earlier session
fi
case "$IDENTIFIER" in
  isbn:*) zotero-cli --json add isbn "${IDENTIFIER#isbn:}" -c "$COLLECTION" --create-collections ;;
  url:*)  zotero-cli --json add url  "${IDENTIFIER#url:}"  -c "$COLLECTION" --create-collections ;;
  *)      zotero-cli --json add doi  "$IDENTIFIER"         -c "$COLLECTION" --create-collections --if-exists file ;;
esac
```

`--if-exists file` means an item already in the library is filed into the collection, not
duplicated. Append the identifier to the ledger only when the command succeeds; on error print
`error.message`, leave the ledger untouched, and continue with the next work. A failure does not
abort the run, but the run ends by naming every failure.

`add doi` also tries to fetch an open-access PDF itself (Unpaywall, OpenAlex, arXiv via CrossRef,
Semantic Scholar, PubMed Central) and attaches it. When its output carries
`PDF: no open-access PDF found (checked ...)`, record `no OA copy` for that DOI in the report and
move on — do not retry, and do not fetch PDFs from anywhere else in this skill.

Never use `edit --collections` for filing: it replaces an item's collections.

## Report

End with a table of `DOI | outcome`, one row per candidate, then the collection name and key and
the ledger path. Three outcomes:

- `added` — `data.text` starts `Successfully added: **<title>**`, then `Item key:`, `Collections:
  Filed in [...]`, and the item is created.
- `already present` — starts `Already in library: **<title>** (`<KEY>`, matched by DOI ...)`, then
  `Collections: already in [...]`. No new item.
- `failed: <error.message>` — nothing was written for that DOI.

If the authorization gate in Preflight failed, the whole report is the setup error and the line
"No Zotero writes were made." Never report success for a run that wrote nothing.

## BibTeX for the draft

For a Quarto/Pandoc draft, export the collection as a **sidecar** file. Never create or modify a
curated `refs.bib`.

```bash
# primary: Better BibTeX keys (stable citekeys)
curl -fsS "http://127.0.0.1:23119/better-bibtex/collection?/1/$COLLECTION_KEY.bib"
# backup: Zotero's builtin translator (weaker keys)
curl -fsS "http://127.0.0.1:23119/api/users/0/collections/$COLLECTION_KEY/items?format=bibtex&itemType=-attachment"
```

Atomic write with a parse check — a failed fetch must leave no half-written file:

```bash
tmp=$(mktemp); out=refs-zotero.bib
curl -fsS "http://127.0.0.1:23119/better-bibtex/collection?/1/$COLLECTION_KEY.bib" -o "$tmp" \
  || { echo "fetch failed: $?"; rm -f "$tmp"; return 1; }
python3 - "$tmp" <<'PY' || { rm -f "$tmp"; return 1; }
import re, sys
src = open(sys.argv[1], encoding="utf-8").read()
keys = re.findall(r'@\w+\{([^,]+),', src)
dups = {k for k in keys if keys.count(k) > 1}
if not keys:
    sys.exit("no entries parsed")
if dups:
    sys.exit("duplicate keys: " + ", ".join(sorted(dups)))
print(f"{len(keys)} entries, {len(set(keys))} unique keys")
PY
mv "$tmp" "$out"
```

Rules:
- Write `refs-zotero.bib` only. An existing `refs.bib` stays byte-identical; never merge into it.
  In the document, list both: `bibliography: [refs.bib, refs-zotero.bib]`.
- Verify by entry count against the collection and by re-running for a byte-identical file.
- Format `?/1/$KEY.bib`: `/better-bibtex/collection?/0/$KEY/<name>.bib` returns 404
  `path '<KEY>/<name>' not found`.
- `bibtexparser` is not installed; parse with the stdlib `re` above.
- Never use `zotero-cli export` for this.

## PDFs

Attach a PDF the user already has — never download one, and never create a second item for it:

```bash
zotero-cli --json attach "$ITEM_KEY" --file "$PDF"
zotero-cli --json get children "$ITEM_KEY"    # confirm an application/pdf child
```

Ask the user to use Zotero's own "Find Available PDF" for the rest (that is the decided P2 path:
no resolver script, no Unpaywall/CORE/arXiv client). An item with no PDF child goes in the report as
`no PDF attached`; when the user decides there is no OA copy, record it once in the ledger so a
re-run stays silent:

```bash
grep -qxF "no-oa $DOI" .zotero-dois.txt || printf 'no-oa %s\n' "$DOI" >> .zotero-dois.txt
```
