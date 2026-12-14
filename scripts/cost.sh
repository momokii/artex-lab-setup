#!/usr/bin/env bash
# Show what the runs actually cost, per task, using the active profile's prices.
#
# Measured baseline (three all-rounder runs, 2026-12-13): 1831 calls, 68.3M input
# (87-88% cache read, ~37k input per call), 2.16M output -> ~$2.77 list for
# 8 findings. The per-call input is dominated by the tool schemas (75 tools,
# ~38 KB) plus the system prompt, not by the target.
#
# Usage:
#   ./scripts/cost.sh              # every task that has usage, newest first
#   ./scripts/cost.sh --task 34    # one task
#   ./scripts/cost.sh --total      # one line for the whole database
set -euo pipefail
# shellcheck source=lib/compose.sh
. "$(dirname "${BASH_SOURCE[0]}")/lib/compose.sh"
enter_lab

TASK=""
TOTAL_ONLY=0
while [ $# -gt 0 ]; do
  case "$1" in
    --task) TASK="${2:?--task needs an id}"; shift 2 ;;
    --total) TOTAL_ONLY=1; shift ;;
    -h|--help) sed -n '2,14p' "$0"; exit 0 ;;
    *) die "unknown argument: $1" ;;
  esac
done

UI=$(ui_url)
JWT=$(cat "$LAB/.lab-jwt" 2>/dev/null || true)
[ -n "$JWT" ] || die "FAIL: no session at $LAB/.lab-jwt; run ./scripts/api-setup.sh"
WORK=$(mktemp -d); trap 'rm -rf "$WORK"' EXIT
curl_auth_conf "$WORK/auth.conf" "$JWT"

curl -sS --max-time 10 -o "$WORK/prof.json" -K "$WORK/auth.conf" "$UI/api/llm/profiles"
if [ -n "$TASK" ]; then
  dc exec -T postgres psql -U "${POSTGRES_USER:-artex}" -d "${POSTGRES_DB:-artex}" -tAF'|' -c \
    "select task_id, count(*), sum(input_tokens), sum(output_tokens), coalesce(sum(cache_read),0)
     from llm_usage where task_id='$TASK' group by task_id;" > "$WORK/usage"
else
  dc exec -T postgres psql -U "${POSTGRES_USER:-artex}" -d "${POSTGRES_DB:-artex}" -tAF'|' -c \
    "select coalesce(task_id,'-'), count(*), sum(input_tokens), sum(output_tokens), coalesce(sum(cache_read),0)
     from llm_usage group by 1 order by 1 desc;" > "$WORK/usage"
fi

WORK="$WORK" TOTAL_ONLY="$TOTAL_ONLY" python3 - <<'PY'
import json, os, pathlib

wd = pathlib.Path(os.environ["WORK"])
prof = json.loads((wd / "prof.json").read_text())
rows = prof if isinstance(prof, list) else prof.get("profiles", prof)
p = ([x for x in rows if x.get("is_default")] or rows)[0]
pin = float(p.get("price_input_per_m") or 0)
pout = float(p.get("price_output_per_m") or 0)
pcache = float(p.get("price_cache_read_per_m") or 0)

def money(v):
    return f"${v:.2f}"

lines = [l.strip() for l in (wd / "usage").read_text().splitlines() if l.strip()]
if not lines:
    print("no usage recorded")
    raise SystemExit(0)

total_usd = 0.0
total_only = os.environ.get("TOTAL_ONLY") == "1"
if not total_only:
    print(f"prices from profile {p.get('model')}: in ${pin}/M  out ${pout}/M  cache-read ${pcache}/M")
    print(f"{'task':>6} {'calls':>6} {'in_M':>7} {'cache%':>7} {'out_K':>7} {'list$':>8}")
    print("-" * 46)
for line in lines:
    tid, calls, inp, out, cache = line.split("|")
    calls, inp, out, cache = int(calls), int(inp), int(out), int(cache)
    uncached = max(inp - cache, 0)
    usd = uncached / 1e6 * pin + cache / 1e6 * pcache + out / 1e6 * pout
    total_usd += usd
    pct = (100.0 * cache / inp) if inp else 0
    if not total_only:
        print(f"{tid:>6} {calls:>6} {inp/1e6:>7.1f} {pct:>6.0f}% {out/1e3:>7.1f} {money(usd):>8}")
if total_only:
    print(money(total_usd))
else:
    print("-" * 46)
    print(f"{'TOTAL':>6} {'':>6} {'':>7} {'':>7} {'':>7} {money(total_usd):>8}  (list; OpenCode Go allowance is roughly 0.6x list)")
PY
