#!/usr/bin/env bash
# Prune lab data that is safe to drop. Dry run by default.
#
# Scope is deliberately narrow:
#   * data/egress-audit/<task>/ — append-only JSONL per task, one directory per
#     task. Deleting a whole directory is safe and loses only the audit trail.
#   * data/tasks — NEVER (it holds the evidence a report cites).
#   * data/traffic — NEVER by this script: `_ca`, `_index` and `_blobs` are one
#     store (the recording proxy's CA and its SQLite index point at the blobs).
#     An mtime sweep at depth 1 selects exactly those three directories, so a
#     naive "retention" would delete the CA and the index while looking correct.
#     Clearing traffic needs the application's own archive/rollover path.
#
# Usage:
#   ./scripts/prune.sh                      # show what would go (default 14 days)
#   ./scripts/prune.sh --days 30 --apply    # delete egress-audit dirs older than 30d
set -euo pipefail
# shellcheck source=lib/compose.sh
. "$(dirname "${BASH_SOURCE[0]}")/lib/compose.sh"
enter_lab

DAYS=14
APPLY=0
while [ $# -gt 0 ]; do
  case "$1" in
    --days) DAYS="${2:?--days needs a number}"; shift 2 ;;
    --apply) APPLY=1; shift ;;
    -h|--help) sed -n '2,19p' "$0"; exit 0 ;;
    *) die "unknown argument: $1" ;;
  esac
done
case "$DAYS" in
  ''|*[!0-9]*) die "FAIL: --days must be a positive integer" ;;
esac
[ "$DAYS" -ge 1 ] || die "FAIL: --days must be at least 1"

echo "Retention: ${DAYS} days ($([ "$APPLY" = "1" ] && echo APPLY || echo 'dry run, add --apply'))"

# One find, one action: the old two-find version could delete a directory that
# appeared between the count and the delete (TOCTOU).
mapfile -t stale < <(dc exec -T artex-runner sh -c \
  "find /app/data/egress-audit -mindepth 1 -maxdepth 1 -type d -mtime +$DAYS 2>/dev/null" || true)

if [ "${#stale[@]}" -eq 0 ]; then
  echo "  /app/data/egress-audit: nothing older than ${DAYS}d"
else
  echo "  /app/data/egress-audit: ${#stale[@]} task dir(s) older than ${DAYS}d"
  printf '    %s\n' "${stale[@]:0:5}"
  [ "${#stale[@]}" -gt 5 ] && echo "    ... and $(( ${#stale[@]} - 5 )) more"
  if [ "$APPLY" = "1" ]; then
    for path in "${stale[@]}"; do
      case "$path" in
        /app/data/egress-audit/*) dc exec -T artex-runner rm -rf "$path" ;;
        *) die "FAIL: refusing to delete unexpected path: $path" ;;
      esac
    done
    echo "    deleted"
  fi
fi

echo "  /app/data/tasks:       never pruned (task evidence)"
echo "  /app/data/traffic:     never pruned here (_ca + _index + _blobs are one store)"
if dc ps -q artex >/dev/null 2>&1; then
  printf '  traffic size:          '
  dc exec -T artex sh -c 'du -sh /app/data/traffic 2>/dev/null | cut -f1' || echo "?"
fi
echo "Done."
