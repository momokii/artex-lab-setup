#!/usr/bin/env bash
# Summarise the per-task egress audit: what each task actually contacted.
#
# The audit is the evidence that scope was respected. Reading 14 JSONL files by
# hand is not a review, it is archaeology, so this prints one row per task plus a
# verdict. `--fail-on-deny` makes it usable as a gate after a run.
#
# Usage:
#   ./scripts/audit-egress.sh                 # table for every task
#   ./scripts/audit-egress.sh --task 24       # one task
#   ./scripts/audit-egress.sh --fail-on-deny  # exit 1 if any request was denied
#   ./scripts/audit-egress.sh --since 2026-12-11
set -euo pipefail
# shellcheck source=lib/compose.sh
. "$(dirname "${BASH_SOURCE[0]}")/lib/compose.sh"
enter_lab

TASK=""
FAIL_ON_DENY=0
SINCE=""
while [ $# -gt 0 ]; do
  case "$1" in
    --task) TASK="${2:?--task needs an id}"; shift 2 ;;
    --since) SINCE="${2:?--since needs a date}"; shift 2 ;;
    --fail-on-deny) FAIL_ON_DENY=1; shift ;;
    -h|--help) sed -n '2,14p' "$0"; exit 0 ;;
    *) die "unknown argument: $1" ;;
  esac
done

runner_id=$(dc ps -q artex-runner 2>/dev/null || true)
[ -n "$runner_id" ] || die "FAIL: artex-runner is not running; the audit lives inside it"

# One exec, one stream: files are owned by the worker uid, so reading them from
# the host needs root, but the runner can read them as-is.
RAW=$(dc exec -T artex-runner sh -c '
  for d in /app/data/egress-audit/*/; do
    [ -d "$d" ] || continue
    echo "###$(basename "$d")"
    cat "$d/egress.jsonl" 2>/dev/null || true
  done
') || die "FAIL: could not read the audit from the runner"

printf '%s\n' "$RAW" | TASK="$TASK" SINCE="$SINCE" FAIL_ON_DENY="$FAIL_ON_DENY" \
  python3 "$LAB/scripts/lib/egress-report.py"
