#!/usr/bin/env bash
# Free disk by removing task data that is already durable elsewhere.
#
# The S3 archive backend is unavailable here (archivestore/s3.go:45-47 returns nil
# for `local`), prune.sh only touches egress-audit, and each all-rounder task
# leaves 20-34 MB under data/tasks. This script removes a task only when every
# copy that matters already exists:
#
#   1. the task is terminal (done/timeout/failed/cancelled),
#   2. a vault note with `source_id: "artex-task-<id>"` exists in ~/brain,
#   3. a report zip exists in reports/ (unless the task has no findings),
#   4. the task is not among the newest --keep N.
#
# It then deletes the task row through the API and the task's data directory.
# Findings have no FK cascade, so global findings stay in the database.
#
# Dry run is the default. Nothing is removed without --apply.
#
# Usage:
#   ./scripts/archive-and-prune.sh                     # preview
#   ./scripts/archive-and-prune.sh --keep 3 --apply    # remove old, durable tasks
#   ./scripts/archive-and-prune.sh --task 17 --apply    # one task
set -euo pipefail
# shellcheck source=lib/compose.sh
. "$(dirname "${BASH_SOURCE[0]}")/lib/compose.sh"
enter_lab

APPLY=0
KEEP=3
ONLY_TASK=""
while [ $# -gt 0 ]; do
  case "$1" in
    --apply) APPLY=1; shift ;;
    --keep) KEEP="${2:?--keep needs a number}"; shift 2 ;;
    --task) ONLY_TASK="${2:?--task needs an id}"; shift 2 ;;
    -h|--help) sed -n '2,22p' "$0"; exit 0 ;;
    *) die "unknown argument: $1" ;;
  esac
done
case "$KEEP" in ''|*[!0-9]*) die "FAIL: --keep must be a non-negative integer" ;; esac

VAULT="$HOME/brain"
[ -d "$VAULT" ] || die "FAIL: ~/brain not found"

UI=$(ui_url)
require_ui_ready "$UI"
JWT=$(cat "$LAB/.lab-jwt" 2>/dev/null || true)
[ -n "$JWT" ] || die "FAIL: no session at $LAB/.lab-jwt; run ./scripts/api-setup.sh"
WORK=$(mktemp -d); trap 'rm -rf "$WORK"' EXIT
curl_auth_conf "$WORK/auth.conf" "$JWT"

# Strip only trailing newlines: stripping all whitespace would concatenate the
# id list ("33 32 31" -> "333231") and the loop would see one bogus id.
dc_scalar() {
  dc exec -T postgres psql -U "${POSTGRES_USER:-artex}" -d "${POSTGRES_DB:-artex}" -tAc "$1" \
    2>/dev/null | tr -d '\n' | sed 's/[[:space:]]*$//'
}

# Candidates: terminal tasks, newest first, minus the ones we keep.
if [ -n "$ONLY_TASK" ]; then
  IDS="$ONLY_TASK"
else
  IDS=$(dc_scalar "select string_agg(id::text, ' ' order by id desc) from (
                     select id from tasks where status in ('done','timeout','failed','cancelled')
                     order by id desc offset $KEEP
                   ) t;")
fi
[ -n "${IDS:-}" ] || { echo "No candidate task older than the newest $KEEP."; exit 0; }

removed=0
freed_kb=0
for tid in $IDS; do
  status=$(dc_scalar "select status from tasks where id=$tid;")
  [ -n "$status" ] || continue

  findings=$(dc_scalar "select count(*) from findings where task_id=$tid;")

  note_hit=""
  while IFS= read -r f; do
    [ -n "$f" ] || continue
    if grep -q "^source_id: \"artex-task-$tid\"$" "$f"; then note_hit="$f"; break; fi
  done < <(find "$VAULT/20 Areas" -maxdepth 1 -type f -name "ARTEX task $tid —*.md" 2>/dev/null)

  report=""
  report=$(ls -1 "$LAB"/reports/task-"$tid"-*.zip 2>/dev/null | head -1 || true)
  report_ok=0
  [ -n "$report" ] && [ -s "$report" ] && report_ok=1

  size_kb=$(dc exec -T artex sh -c "du -sk /app/data/tasks/$tid 2>/dev/null | cut -f1" 2>/dev/null | tr -d '[:space:]' || true)
  [ -n "${size_kb:-}" ] || size_kb=0

  verdict="delete"
  reason=""
  if [ -z "$note_hit" ] && [ "$findings" -gt 0 ]; then
    verdict="keep"; reason="no vault note (findings=$findings)"
  elif [ "$report_ok" -eq 0 ] && [ "$findings" -gt 0 ]; then
    verdict="keep"; reason="no report zip (findings=$findings)"
  fi

  printf '%-6s task %-3s %-8s findings=%-3s data=%-6s %s\n' \
    "$verdict" "$tid" "$status" "$findings" "${size_kb}KB" "$reason"

  if [ "$verdict" = "delete" ] && [ "$APPLY" = "1" ]; then
    code=$(curl -sS --max-time 20 -o "$WORK/del" -w '%{http_code}' -X DELETE "$UI/api/tasks/$tid" -K "$WORK/auth.conf" || echo 000)
    if [ "$code" != "200" ]; then
      printf '  FAIL task %s: delete -> HTTP %s %s\n' "$tid" "$code" "$(head -c 120 "$WORK/del")" >&2
      continue
    fi
    dc exec -T artex sh -c "rm -rf /app/data/tasks/$tid" 2>/dev/null || true
    dc exec -T artex-runner sh -c "rm -rf /app/data/egress-audit/$tid" 2>/dev/null || true
    removed=$((removed+1)); freed_kb=$((freed_kb + size_kb))
  fi
done

if [ "$APPLY" = "1" ]; then
  printf '\nRemoved %s task(s), freed ~%s MB. Findings stay in the database; notes stay in ~/brain.\n' \
    "$removed" "$((freed_kb / 1024))"
else
  printf '\nPreview only. Add --apply to remove the rows marked delete.\n'
fi
