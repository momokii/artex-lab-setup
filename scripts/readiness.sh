#!/usr/bin/env bash
# Readiness gate: one command that proves this lab is configured as intended.
#
# verify.sh proves the *port and pin* invariants. This gate proves the *runtime*
# settings that are otherwise easy to lose: agent clocks, budgets, backup timer,
# reaping, and egress posture. Each failure names the fix.
#
# Design rules learned the hard way:
#   * a failed probe must FAIL, never silently pass (empty string is not "0");
#   * values are read from the running containers, not from .env on disk, so a
#     stale file cannot produce a green gate;
#   * the summary always prints, even when a probe blows up.
#
# Usage: ARTEX_TAILNET=1 ./scripts/readiness.sh
# Exit: 0 = ready · 1 = at least one hard check failed
set -euo pipefail
# shellcheck source=lib/compose.sh
. "$(dirname "${BASH_SOURCE[0]}")/lib/compose.sh"
enter_lab

FAILS=0
WARNS=0
pass() { printf 'PASS  %-18s %s\n' "$1" "$2"; }
warn() { printf 'WARN  %-18s %s\n' "$1" "$2"; WARNS=$((WARNS+1)); }
fail() { printf 'FAIL  %-18s %s\n' "$1" "$2"; FAILS=$((FAILS+1)); }
summary() { printf '\n%s hard failure(s), %s warning(s)\n' "$FAILS" "$WARNS"; }

# Integer comparison that treats empty/non-numeric as "unknown" instead of
# letting `[ "" -ge 4 ]` error out under `set -e`.
ge() { # ge VALUE THRESHOLD
  case "${1:-}" in ''|*[!0-9]*) return 1 ;; esac
  [ "$1" -ge "$2" ]
}

# Container-side env value: what the process actually sees, not what .env says.
container_env() {
  docker exec artex-artex-1 printenv "$1" 2>/dev/null | tr -d '[:space:]' || true
}

# Every psql probe is wrapped: a database failure must surface as a FAIL line,
# not as a silent exit before the summary.
psql_scalar() {
  local out
  out=$(dc exec -T postgres psql -U "${POSTGRES_USER:-artex}" -d "${POSTGRES_DB:-artex}" \
        -tAc "$1" 2>/dev/null) || return 1
  printf '%s' "$out" | tr -d '[:space:]'
}

# --- 1. source pin + port/bind invariants (delegated, not reimplemented) ------
if out=$(ARTEX_TAILNET="${ARTEX_TAILNET:-0}" "$LAB/scripts/verify.sh" 2>&1); then
  pass "verify.sh" "$(printf '%s' "$out" | tail -1)"
else
  fail "verify.sh" "$(printf '%s' "$out" | tail -1)"
fi

# --- 2. stack up ------------------------------------------------------------
UI=$(ui_url) || UI=""
if [ -n "$UI" ] && code=$(curl -sS -o /dev/null -w '%{http_code}' --max-time 5 "$UI/api/auth/status" 2>/dev/null) && [ "$code" = "200" ]; then
  pass "panel" "$UI/api/auth/status -> 200"
else
  fail "panel" "no answer on ${UI:-<unresolved UI url>}; start it with ./scripts/up.sh"
fi

if ! docker ps --format '{{.Names}}' | grep -qx 'artex-postgres-1'; then
  fail "postgres" "container artex-postgres-1 not running; ./scripts/up.sh"
  summary
  exit 1
fi

# --- 3. agent clocks --------------------------------------------------------
# A worker intent must be able to END before the task deadline, otherwise the
# planner never gets a round in which to close goals from the facts the workers
# produced (measured: with run_seconds=3600 and timeout=3600 every goal stayed
# open). 600s is the planner heartbeat floor; 900-1800 is the useful band.
MIN_RUN=$(psql_scalar "select coalesce(min(run_seconds),0) from agents where run_seconds > 0 and key <> 'auto'" || echo "")
MAX_RUN=$(psql_scalar "select coalesce(max(run_seconds),0) from agents where run_seconds > 0 and key <> 'auto'" || echo "")
if [ -z "${MIN_RUN:-}" ]; then
  fail "agent clocks" "cannot read agents table (database unavailable)"
elif ge "${MIN_RUN:-}" 600 && ge "${MAX_RUN:-}" 600; then
  pass "agent clocks" "run_seconds ${MIN_RUN}-${MAX_RUN}s (floor 600, band 600-3600)"
else
  fail "agent clocks" "min run_seconds=${MIN_RUN}s is below the 600s planner heartbeat floor"
fi

# --- 4. budgets (from the running container, not from .env) ----------------
TASK_BUDGET=$(container_env ARTEX_TASK_BUDGET_TOKENS)
INTENT_BUDGET=$(container_env ARTEX_INTENT_BUDGET_TOKENS)
if ge "${TASK_BUDGET:-}" 4000000; then
  pass "task budget" "${TASK_BUDGET} tokens (>=4M)"
elif [ -z "${TASK_BUDGET:-}" ]; then
  fail "task budget" "container has no ARTEX_TASK_BUDGET_TOKENS; .env is stale — recreate with ./scripts/up.sh"
else
  fail "task budget" "ARTEX_TASK_BUDGET_TOKENS=${TASK_BUDGET}; a 12M run needs headroom for the final planner round"
fi
if ge "${INTENT_BUDGET:-}" 200000; then
  pass "intent budget" "${INTENT_BUDGET} tokens (>=200k)"
elif [ -z "${INTENT_BUDGET:-}" ]; then
  fail "intent budget" "container has no ARTEX_INTENT_BUDGET_TOKENS; recreate with ./scripts/up.sh"
else
  fail "intent budget" "ARTEX_INTENT_BUDGET_TOKENS=${INTENT_BUDGET}; one worker can otherwise eat the whole cycle"
fi

# --- 4b. dispatch math ------------------------------------------------------
# settle drain lets in-flight workers spend the remaining budget; if that crosses
# the hard ceiling the final planner round is skipped (engine_timeout.go:265-267)
# and goals never close. Keep workers × intent budget inside the reserve.
WORKERS=""
if [ -f "$LAB/.lab-jwt" ]; then
  curl_auth_conf /tmp/.readiness-auth.conf "$(cat "$LAB/.lab-jwt")"
  WORKERS=$(curl -sS --max-time 8 -K /tmp/.readiness-auth.conf "$UI/api/settings" 2>/dev/null \
    | python3 -c 'import json,sys;print(json.load(sys.stdin).get("workers",0))' 2>/dev/null || echo "")
  rm -f /tmp/.readiness-auth.conf
fi
if ge "${WORKERS:-0}" 1 && ge "${INTENT_BUDGET:-0}" 1 && ge "${TASK_BUDGET:-0}" 1; then
  reserve=$(( TASK_BUDGET / 20 ))          # max(5%, 20k)
  ge "$reserve" 20000 || reserve=20000
  drain=$(( WORKERS * INTENT_BUDGET ))
  if [ "$drain" -lt "$reserve" ]; then
    pass "dispatch math" "workers ${WORKERS} x intent ${INTENT_BUDGET} = ${drain} < reserve ${reserve}"
  else
    fail "dispatch math" "workers ${WORKERS} x intent ${INTENT_BUDGET} = ${drain} >= reserve ${reserve}; drain overshoot skips the goal-closing planner round — lower workers or the intent budget"
  fi
else
  warn "dispatch math" "cannot compute (workers=${WORKERS:-?} intent=${INTENT_BUDGET:-?} task=${TASK_BUDGET:-?})"
fi

# --- 5. sandbox + egress posture -------------------------------------------
SANDBOX=$(container_env ARTEX_SANDBOX)
case "$SANDBOX" in
  required)
    pass "sandbox" "required (per-task worker + egress proxy)" ;;
  off)
    warn "sandbox" "OFF — no per-task container and no egress proxy; tools run in the panel with unrestricted network (any target, no scope confinement)" ;;
  *)
    fail "sandbox" "ARTEX_SANDBOX='${SANDBOX:-unset}' in the container; want required or off" ;;
esac

if [ "$SANDBOX" = "required" ]; then
  if docker ps --format '{{.Names}}' | grep -qx 'artex-artex-runner-1'; then
    health=$(docker inspect artex-artex-runner-1 --format '{{.State.Health.Status}}' 2>/dev/null || echo present)
    [ "$health" = "healthy" ] \
      && pass "runner" "healthy" \
      || fail "runner" "status='$health'; per-task sandbox cannot start"
  else
    fail "runner" "artex-runner not running; per-task sandbox cannot start"
  fi
else
  warn "runner" "not used while ARTEX_SANDBOX=off"
fi

if docker ps --format '{{.Names}}' | grep -q egress-guard; then
  pass "egress-guard" "running (host-level allowlist)"
else
  warn "egress-guard" "OFF — and with sandbox off no per-task proxy either: egress is unrestricted (see READINESS.md)"
fi

# DNS enrichment resolves target names outside the recording proxy
# (enrich/enrich.go:258 calls it "ungated"), so it must be explicitly off or
# pinned to resolvers the operator chose.
DNSR=$(container_env ARTEX_DNS_RESOLVERS)
case "$DNSR" in
  off)  pass "dns posture" "off (enrichment fail-closed)" ;;
  "")   fail "dns posture" "unset; enrichment resolves target names outside the proxy — set ARTEX_DNS_RESOLVERS=off" ;;
  *)    pass "dns posture" "explicit resolvers: $DNSR" ;;
esac

# --- 6. backup: freshness from the dump's mtime, not the directory name ----
# backup.sh creates the directory first and writes the dump after, so a failed
# run leaves a fresh empty directory behind. mtime of postgres.dump is the only
# honest timestamp; the checksum file proves the snapshot was complete.
newest=""
newest_mtime=0
for d in "$LAB/backups"/[0-9]*Z; do
  [ -f "$d/postgres.dump" ] || continue
  [ -f "$d/SHA256SUMS" ] || continue
  m=$(stat -c %Y "$d/postgres.dump" 2>/dev/null || echo 0)
  if [ "$m" -gt "$newest_mtime" ]; then newest_mtime="$m"; newest=$(basename "$d"); fi
done
if ! systemctl --user is-active --quiet artex-backup.timer 2>/dev/null; then
  fail "backup" "artex-backup.timer inactive; ./scripts/install-backup-timer.sh"
elif [ -z "$newest" ]; then
  fail "backup" "no complete snapshot (postgres.dump + SHA256SUMS); run ./scripts/backup.sh"
else
  age_h=$(( ( $(date -u +%s) - newest_mtime ) / 3600 ))
  if [ "$age_h" -le 48 ] && [ "$age_h" -ge 0 ]; then
    pass "backup" "timer active; newest complete snapshot '$newest' ${age_h}h old"
  else
    fail "backup" "newest complete snapshot '$newest' is ${age_h}h old (>48h); run ./scripts/backup.sh"
  fi
fi

# --- 7. reaping: only count objects the reaper would actually remove ------
# A paused task keeps its containers on purpose, so counting raw containers
# produced a FAIL whose suggested fix (reap.sh) refused to act.
if [ -n "${JWT_AVAILABLE:-}" ] || [ -f "$LAB/.lab-jwt" ]; then
  curl_auth_conf /tmp/.readiness-auth.conf "$(cat "$LAB/.lab-jwt")"
  orphans=0
  unknown=0
  for cid in $(docker ps -aq --filter label=artex.task 2>/dev/null); do
    tid=$(docker inspect -f '{{index .Config.Labels "artex.task"}}' "$cid" 2>/dev/null || true)
    [ -n "$tid" ] || continue
    code=$(curl -sS --max-time 8 -o /tmp/.readiness-task.json -w '%{http_code}' \
      -K /tmp/.readiness-auth.conf "$UI/api/tasks/$tid" 2>/dev/null || echo 000)
    state=$(case "$code" in 200) python3 -c 'import json;print(json.load(open("/tmp/.readiness-task.json")).get("status","") or "unknown")' 2>/dev/null || echo unknown ;; 404) echo gone ;; *) echo error ;; esac)
    case "$state" in
      done|completed|timeout|failed|cancelled|gone) orphans=$((orphans+1)) ;;
      *) unknown=$((unknown+1)) ;;
    esac
  done
  rm -f /tmp/.readiness-auth.conf /tmp/.readiness-task.json
  if [ "$orphans" -gt 0 ]; then
    fail "reap" "$orphans orphaned task container(s); ./scripts/reap.sh --apply"
  elif [ "$unknown" -gt 0 ]; then
    # Cannot tell paused from orphaned: say so instead of claiming clean.
    warn "reap" "$unknown task container(s) with unreadable status; check the API session"
  else
    pass "reap" "no orphaned task containers"
  fi
else
  warn "reap" "no API session (.lab-jwt); cannot tell orphaned from paused containers"
fi

# --- 8. LLM rate limit + failover -------------------------------------------
# Measured: with 6 workers and no client-side rate limit the provider returned
# HTTP 429 eight times in one session. A pool with bind_fallback lets a run
# survive a provider wobble instead of dying on the first burst.
if [ -f "$LAB/.lab-jwt" ]; then
  curl_auth_conf /tmp/.readiness-auth.conf "$(cat "$LAB/.lab-jwt")"
  if code=$(curl -sS --max-time 8 -o /tmp/.readiness-prof.json -w '%{http_code}' \
        -K /tmp/.readiness-auth.conf "$UI/api/llm/profiles" 2>/dev/null) && [ "$code" = "200" ]; then
    rps=$(python3 -c '
import json
d = json.load(open("/tmp/.readiness-prof.json"))
rows = d if isinstance(d, list) else d.get("profiles", d)
vals = [float(p.get("rate_per_second") or 0) for p in rows]
print(f"{min(vals):.0f}" if vals else "0")
' 2>/dev/null || echo 0)
    if ge "${rps:-0}" 1; then
      pass "llm limit" "min rate_per_second=${rps} (>0)"
    else
      fail "llm limit" "no client-side rate limit; set rate_per_second (e.g. 3) to stop the 429 bursts"
    fi
  else
    warn "llm limit" "cannot read LLM profiles (HTTP ${code:-000})"
  fi
  if code=$(curl -sS --max-time 8 -o /tmp/.readiness-set.json -w '%{http_code}' \
        -K /tmp/.readiness-auth.conf "$UI/api/settings" 2>/dev/null) && [ "$code" = "200" ]; then
    pool=$(python3 -c 'import json;print(str(json.load(open("/tmp/.readiness-set.json")).get("llm_pool_enabled")).lower())' 2>/dev/null || echo false)
    fb=$(python3 -c 'import json;print(str(json.load(open("/tmp/.readiness-set.json")).get("llm_pool_bind_fallback")).lower())' 2>/dev/null || echo false)
    # server/llmpool.go:312 — the pool does nothing with fewer than two members,
    # so "enabled" alone is not failover. Count the chain before claiming it.
    members=$(python3 -c '
import json
d = json.load(open("/tmp/.readiness-prof.json"))
rows = d if isinstance(d, list) else d.get("profiles", d)
print(len({p.get("id") for p in rows if not p.get("pool_exclude")}))
' 2>/dev/null || echo 0)
    if [ "$pool" != "true" ]; then
      fail "llm failover" "llm_pool_enabled=false; a provider wobble ends the run"
    elif ge "${members:-0}" 2 && [ "$fb" = "true" ]; then
      pass "llm failover" "pool enabled + bind fallback, ${members} profiles in the chain"
    elif ge "${members:-0}" 2; then
      warn "llm failover" "pool has ${members} profiles but bind_fallback off"
    else
      warn "llm failover" "pool enabled but only ${members:-0} profile(s); llmpool.go:312 makes it a no-op — add a second profile with its own credentials for real failover"
    fi
  else
    warn "llm failover" "cannot read settings (HTTP ${code:-000})"
  fi
  rm -f /tmp/.readiness-auth.conf /tmp/.readiness-prof.json /tmp/.readiness-set.json
else
  warn "llm limit" "no API session (.lab-jwt); cannot check rate limit or pool"
fi

# --- 9. notification (informational, but a 401 is not "no channels") ------
if [ -f "$LAB/.lab-jwt" ]; then
  curl_auth_conf /tmp/.readiness-auth.conf "$(cat "$LAB/.lab-jwt")"
  code=$(curl -sS --max-time 5 -o /tmp/.readiness-ch.json -w '%{http_code}' \
    -K /tmp/.readiness-auth.conf "$UI/api/notify/channels" 2>/dev/null || echo 000)
  rm -f /tmp/.readiness-auth.conf
  if [ "$code" = "200" ]; then
    channels=$(python3 -c 'import json;print(len(json.load(open("/tmp/.readiness-ch.json")).get("channels") or []))' 2>/dev/null || echo 0)
    [ "${channels:-0}" -gt 0 ] \
      && pass "notify" "$channels channel(s) configured" \
      || warn "notify" "no channel configured; findings do not leave the panel automatically"
  else
    warn "notify" "cannot read notify settings (HTTP $code); session may be expired"
  fi
  rm -f /tmp/.readiness-ch.json
else
  warn "notify" "no API session (.lab-jwt); cannot check channels"
fi

summary
[ "$FAILS" -eq 0 ] || exit 1
echo "readiness: OK"
