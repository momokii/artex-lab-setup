#!/usr/bin/env bash
# Copy scripts/overlays from the reference lab into this repository, then show the diff.
#
# This repo is documentation: the reference deployment lives elsewhere and keeps
# running. Syncing is manual and reviewable — you see the diff, then commit it.
#
# Usage: ./scripts/sync-from-reference.sh /path/to/reference-lab [--apply]
set -euo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
REF="${1:-$HOME/cybersec/artex-lab}"
APPLY=0
[ "${2:-}" = "--apply" ] && APPLY=1

[ -d "$REF/artex" ] || { echo "FAIL: $REF does not look like the reference lab" >&2; exit 1; }
cd "$REF"; git rev-parse HEAD >/dev/null 2>&1 || { echo "FAIL: reference is not a git repo" >&2; exit 1; }

files=$(git ls-files 'scripts/*' 'verify/*' 'docker-compose.lab.yml' 'docker-compose.tailnet.yml')
if [ "$APPLY" != "1" ]; then
  echo "Would copy $(printf '%s\n' "$files" | wc -l) file(s) from $REF:"
  printf '  %s\n' $files
  echo
  echo "Diff against this repo:"
  while IFS= read -r f; do
    [ -f "$HERE/$f" ] || { echo "  new      $f"; continue; }
    cmp -s "$REF/$f" "$HERE/$f" || echo "  differs  $f"
  done <<< "$files"
  echo
  echo "Add --apply to copy."
  exit 0
fi

while IFS= read -r f; do
  mkdir -p "$HERE/$(dirname "$f")"
  cp -p "$REF/$f" "$HERE/$f"
done <<< "$files"
echo "Copied $(printf '%s\n' "$files" | wc -l) file(s). Review with: git -C '$HERE' diff"
