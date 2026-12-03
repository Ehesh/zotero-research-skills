# zotero-pi-skills

Three [Pi](https://github.com/badlogic/pi-mono) skills that connect
[academic-research-skills (ARS)](https://github.com/Imbad0202/academic-research-skills) output to
your Zotero library — file verified references, annotate the PDFs, pull the evidence back, and
export a BibTeX sidecar.

Nothing is installed into ARS and no ARS file is edited, so updating ARS cannot break these skills.

| Skill | What it does |
| --- | --- |
| `skills/zotero-refs` | Files a project's verified sources into a Zotero collection named after the project. One identifier per work (DOI → ISBN → URL → title → BibTeX), reuses existing items instead of duplicating them, keeps an append-only `*.zotero-dois.txt` ledger, and exports a Quarto/BibTeX sidecar. |
| `skills/zotero-evidence` | Reads a paper's PDF through `zotero-cli`, plans one highlight per claim, gates every write on a dry run, writes tagged annotations, and pulls everything back into an evidence table the writer may cite from. |
| `skills/zotero-pipeline` | Runs the whole chain in stages with a fresh context per stage: search → file → read and highlight → pull back. Keeps a search agent's rejected candidates out of a reading agent's context, and makes every stage resumable. |

## Requirements

- **Zotero 7**, running, with its local API enabled:
  Settings → Advanced → *Allow other applications on this computer to communicate with Zotero*
  (default port `23119`).
- **`zotero-mcp-server` ≥ 0.17** — provides the `zotero-cli` command these skills use. Install with
  the `pdf` extra so PDF reading works:

  ```bash
  uv tool install "zotero-mcp-server[pdf]"
  # or: pipx install "zotero-mcp-server[pdf]"
  ```

  Verify: `command -v zotero-cli` prints a path. (Do **not** check with `zotero-cli --version`; it
  exits 2.)
- `jq` and `python3` (used for the authorization check and JSON shaping).
- **Pi** with skills support (skills live in `~/.pi/agent/skills/`).
- *Optional:* Better BibTeX in Zotero for the fastest BibTeX export (the skills fall back to
  Zotero's own `/api/users/0/.../items?format=bibtex` endpoint).

## Install

```bash
git clone https://github.com/Ehesh/zotero-research-skills
cd zotero-research-skills
./install.sh
```

`install.sh` copies the three skills into `~/.pi/agent/skills/` and checks that `zotero-cli` is on
`PATH`. Manual equivalent:

```bash
mkdir -p ~/.pi/agent/skills
cp -r skills/* ~/.pi/agent/skills/
```

OpenCode and Claude Code read skills from their own directories; point the installer at one with
`PI_SKILLS_DIR`:

```bash
PI_SKILLS_DIR=~/.config/opencode/skills ./install.sh
```

### Optional: `zotero-fetch-oa` and `zotero-slice`

Two helper scripts, installed to `~/.local/bin` by `install.sh`.

`scripts/zotero-fetch-oa` reports which items in a collection still have no PDF and, with `--apply`,
resolves each title through OpenAlex and attaches an open-access copy when one exists:

```bash
zotero-fetch-oa KH7WAPZB                     # report only
zotero-fetch-oa KH7WAPZB --apply             # download and attach
```

Items with a URL and no DOI are reported as `ONLINE, no PDF expected` — a reference work like WALS is
complete without one. Only what is left under `STILL NEEDS A HUMAN` is a real paywall.

`scripts/zotero-slice` cuts a book section out of a full book PDF and labels the pages with the
printed folios, so the reader, the annotations and the evidence table all say 188 where the file's
page 3 is:

```bash
zotero-slice 6GLWI2GE --source book.pdf --toc "Typometrical" --apply
zotero-slice 6GLWI2GE --source book.pdf --pages 214-224 --apply
zotero-slice --relabel QSS3BA2C --printed-start 186 --apply   # label an attached cut in place
```

`--toc` reads the book's own table of contents, finds the chapter, and cuts to the next entry at the
same level; the printed folio is detected from the pages' running head or foot and must agree across
the range, so neither the page range nor the offset has to be worked out by hand. Front matter before
numbering starts is absorbed; a thin or contested vote is refused, not guessed. The script uses the
`pymupdf` you already have and only provisions one through `uv` when the import fails.

Zotero has no page-extraction feature and does not need one: the book item keeps the full volume, the
bookSection item keeps the range, and the `pages` field makes the citation correct.

## First-time setup

1. Start Zotero and leave it running.
2. Grant local write access **once**:

   ```bash
   zotero-mcp authorize-local
   ```

   Confirm it took:

   ```bash
   jq -e '.local_api.key' ~/.config/zotero-mcp/config.json >/dev/null && echo OK
   ```

   If you keep the key in the environment instead, export `ZOTERO_LOCAL_API_KEY` — both skills accept
   either.
3. Confirm the API answers:

   ```bash
   zotero-cli --json collections search ""
   ```

## Usage

Each skill triggers only on an explicit request (or one offer at the end of an ARS run). Nothing runs
silently.

**Run the whole pipeline**

> Search, file, and annotate everything for this chapter, then pull the evidence back.

`zotero-pipeline` needs three things: a `TOPIC` (keywords for the search), a `COLLECTION`, and a
`CLAIM` — the sentence the evidence has to support. Without a claim there is no reading stage: a
reader that does not know what to prove produces marks on true sentences that establish nothing.

Each stage runs in its own context. The searcher returns identifiers, not summaries; each reader gets
one item key and the claim and returns a count, not the article text; the main agent alone sees the
whole run. Every stage is resumable on its own (`--if-exists file`, `--on-existing skip`), and
readers run 4–6 at a time.

**File references**

> File these references into Zotero.
> Save these DOIs to my Zotero for this project.

The collection is resolved in this order:

1. a `Target collection: <name>` line in the project's `AGENTS.md`;
2. otherwise the project directory name — the skill asks before creating a collection from a generic
   directory name (`Research`, `Documents`, `~`, …), which it will not turn into a collection.

Every filed work gets **one identifier** appended to `<project>/.zotero-dois.txt`: bare for a DOI (so
older ledgers keep working), `isbn:` or `url:` prefixed otherwise. Re-runs skip identifiers already
there, and `--if-exists file` files an existing library item into the collection instead of
duplicating it.

The identifier ladder stops at the first that resolves — DOI, then ISBN, then URL, then a title
search (`collections manage --item-keys … --add-to …`), then BibTeX supplied by ARS. A web resource
with a URL is complete without a PDF; a book section has no ISBN of its own, so the parent volume's
ISBN is not a substitute for the chapter.

**Annotate and pull evidence back**

> Annotate the evidence in this paper.
> Pull the evidence back into an evidence table.

The evidence flow is: `zotero-cli read` for exact quotes → a `zotero-evidence-plan.jsonl` with
`page`, `text`, `comment`, `tags` → `annotations batch --dry-run` must report `failed: 0` →
write with `--on-existing skip` (your own highlights are never touched). Comments say what a passage
establishes; no claim IDs are assigned because claims do not exist yet. Tags always include
`project:<collection>` and `evidence`.

Pull-back writes `<project>/evidence.md` as `| item | page | quote | statement | source |`, one row
per annotation, deduplicated by `annotation_key`, plus `evidence.jsonl` for machines. Scope is
**collection membership**, so your own untagged highlights come along. A row with no comment renders
`statement: (none)`: the writer may quote it but may not attribute a claim to it. A claim with no
evidence row is not written.

**Quarto / BibTeX**

> Export the collection's BibTeX for this draft.

Writes `refs-zotero.bib` beside the draft and never creates or modifies an existing `refs.bib`.
Re-running produces a byte-identical file.

## Rules the skills enforce

- Never edit, fork, or hook ARS.
- **One identifier per work.** Trying a second identifier for something already filed is how libraries
  grow duplicates.
- **No claim, no highlight.** Annotations answer a question; without one there is nothing to answer.
- Never run `zotero-cli export` — it is broken upstream (BibTeX export raises
  `'BibTeX' object has no attribute 'blocks'`; the `bib` format returns APA prose).
- Never use `edit --collections` for filing — it *replaces* an item's collections.
- Never overwrite a curated `refs.bib`; the export is a sidecar only.
- All Zotero writes require `authorize-local` (or `ZOTERO_LOCAL_API_KEY`); on failure the skill
  reports the setup error and stops rather than claiming partial success.
- Annotation quotes come only from `zotero-cli read` output, never from OCR or a model's memory.

## Troubleshooting

| Symptom | Fix |
| --- | --- |
| `zotero-cli: command not found` | `uv tool install "zotero-mcp-server[pdf]"`, then re-open the shell (`~/.local/bin` on `PATH`). |
| API connection refused | Start Zotero; enable *Allow other applications…* in Settings → Advanced. |
| Writes refused / 403 | Run `zotero-mcp authorize-local` once with Zotero open. |
| Dry run reports `failed: 1` | The quote was not found on that page — re-read the page and use the PDF's exact wording; never approximate. |
| Dry run passes, then the write fails with `Connection refused` | Zotero is closed. Reads hit its SQLite file and still work; only writes need the local API. Check with `curl -sf http://127.0.0.1:23119/connector/ping`. |
| `synthesize` returns `papers: 0` | It counts only items that have highlights (or notes), so an unannotated collection is `0` by design. Run the reading stage first. |
| An item with a URL is reported as missing a PDF | That is a web resource, not a gap — cite the page. `zotero-fetch-oa` lists these under `ONLINE, no PDF expected`. |
| Duplicate items | Filing uses `--if-exists file`; if you filed before via another tool, let title lookup reuse the item. |

## Disclaimer

This toolkit was developed with AI assistance to fit one person's research workflow. It is
published as-is: use it at your own discretion. Read the skills before running them — they decide
what to write and where — and fork, modify, or strip parts freely to match your own setup. No
warranty is given and no support is promised.

## License

MIT — see [LICENSE](LICENSE).
