#!/usr/bin/env bash
# Install the zotero-* skills into Pi's skills directory.
set -euo pipefail

dest="${PI_SKILLS_DIR:-$HOME/.pi/agent/skills}"
here="$(cd "$(dirname "$0")" && pwd)"

if ! command -v zotero-cli >/dev/null 2>&1; then
  echo "zotero-cli not found. Install it first:" >&2
  echo '  uv tool install "zotero-mcp-server[pdf]"' >&2
  exit 1
fi

mkdir -p "$dest"
for skill in zotero-refs zotero-evidence; do
  mkdir -p "$dest/$skill"
  cp -r "$here/skills/$skill/." "$dest/$skill/"
  echo "installed $dest/$skill"
done

echo
echo "Next: start Zotero, then run 'zotero-mcp authorize-local' once."
