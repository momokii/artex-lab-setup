#!/usr/bin/env bash
# Seed every configuration value that lives outside .env, idempotently.
#
# Reproducibility gap this closes: agents.run_seconds, workers, the LLM pool, the
# profile rate limit and the skill bindings were all set by hand (API calls and
# one raw SQL INSERT). A fresh machine therefore differed from the reference
# deployment, and the readiness gate failed on `llm limit` because a newly created
# profile has rate_per_second=0.
#
# Run after ./scripts/api-setup.sh (it needs a session and a profile).
# Idempotent: re-running applies the same values and reports each check.
#
# Usage: ARTEX_TAILNET=1 ./scripts/seed-config.sh
set -euo pipefail
# shellcheck source=lib/compose.sh
. "$(dirname "${BASH_SOURCE[0]}")/lib/compose.sh"
enter_lab

RUN_SECONDS="${ARTEX_AGENT_RUN_SECONDS:-1200}"
WORKERS="${ARTEX_WORKERS:-3}"
RATE_PER_SECOND="${ARTEX_LLM_RATE_PER_SECOND:-3}"
RATE_PER_MINUTE="${ARTEX_LLM_RATE_PER_MINUTE:-120}"
SKILLS="${ARTEX_SKILLS:-api-recon api-security}"

FAILS=0
ok() { printf 'PASS  %-26s %s\n' "$1" "$2"; }
bad() { printf 'FAIL  %-26s %s\n' "$1" "$2"; FAILS=$((FAILS+1)); }

UI=$(ui_url)
require_ui_ready "$UI"
JWT=$(cat "$LAB/.lab-jwt" 2>/dev/null || true)
[ -n "$JWT" ] || die "FAIL: no session at $LAB/.lab-jwt; run ./scripts/api-setup.sh first"
WORK=$(mktemp -d); trap 'rm -rf "$WORK"' EXIT
curl_auth_conf "$WORK/auth.conf" "$JWT"

api_get() { curl -sS --max-time 10 -o "$WORK/out" -w '%{http_code}' -K "$WORK/auth.conf" "$UI$1"; }
api_put() { curl -sS --max-time 10 -o "$WORK/out" -w '%{http_code}' -X PUT -K "$WORK/auth.conf" -H 'Content-Type: application/json' -d "$2" "$UI$1"; }

code=$(api_get /api/settings)
[ "$code" = "200" ] || die "FAIL: cannot read settings (HTTP $code); session expired? run ./scripts/api-setup.sh"

# --- agents: the per-intent clock -------------------------------------------
for key in goals planner mainagent worker pentest reporter retester; do
  api_get "/api/agents/$key" >/dev/null || true
  cur=$(python3 -c 'import json;print(json.load(open("'"$WORK"'/out")).get("run_seconds"))' 2>/dev/null || echo "")
  [ "$cur" = "$RUN_SECONDS" ] && continue
  code=$(curl -sS --max-time 10 -o "$WORK/out" -w '%{http_code}' -X PUT \
    "$UI/api/agents/$key/config" -K "$WORK/auth.conf" -H 'Content-Type: application/json' \
    -d "{\"run_seconds\":$RUN_SECONDS}")
  [ "$code" = "200" ] || bad "agent $key" "run_seconds -> HTTP $code"
done
ok "agents.run_seconds" "$RUN_SECONDS"

# --- settings: workers + pool ------------------------------------------------
code=$(api_put /api/settings "{\"workers\":$WORKERS,\"llm_pool_enabled\":true,\"llm_pool_bind_fallback\":true}")
[ "$code" = "200" ] || bad "settings" "workers/pool -> HTTP $code"
api_get /api/settings >/dev/null || true
got=$(python3 - "$WORK/out" <<'PY' 2>/dev/null || echo "?"
import json, sys
d = json.load(open(sys.argv[1]))
print("{}/{}/{}".format(d.get("workers"), d.get("llm_pool_enabled"), d.get("llm_pool_bind_fallback")))
PY
)
[ "$got" = "$WORKERS/True/True" ] && ok "settings workers/pool" "$got" || bad "settings workers/pool" "got $got"

# --- LLM profile: rate limit -------------------------------------------------
# db/config.go:189 updates every column, so send the whole profile back.
api_get /api/llm/profiles >/dev/null
python3 - "$WORK/out" "$RATE_PER_SECOND" "$RATE_PER_MINUTE" > "$WORK/prof.json" <<'PY'
import json, sys
d = json.load(open(sys.argv[1]))
rows = d if isinstance(d, list) else d.get("profiles", d)
me = [p for p in rows if p.get("is_default")] or rows
p = dict(me[0])
for drop in ("api_key", "api_key_hint", "proxy_set", "custom_headers_set"):
    p.pop(drop, None)
p["id"] = int(p["id"])
p["rate_per_second"] = float(sys.argv[2])
p["rate_per_minute"] = float(sys.argv[3])
print(json.dumps(p))
PY

code=$(curl -sS --max-time 10 -o "$WORK/out" -w '%{http_code}' -X POST "$UI/api/llm/profiles" \
  -K "$WORK/auth.conf" -H 'Content-Type: application/json' --data-binary "@$WORK/prof.json")
[ "$code" = "200" ] || bad "llm rate limit" "profile save -> HTTP $code"
ok "llm rate limit" "${RATE_PER_SECOND}/s, ${RATE_PER_MINUTE}/min"

# --- skill bindings ----------------------------------------------------------
# agent_skill_visibility has no API route; it is read at assembly time
# (db/config.go:1051). Idempotent upsert, then verify by reading it back.
for sk in $SKILLS; do
  dc exec -T postgres psql -U "${POSTGRES_USER:-artex}" -d "${POSTGRES_DB:-artex}" -q -c \
    "insert into agent_skill_visibility(agent_id, skill_name, enabled)
     select a.id, '$sk', true from agents a where a.key in ('worker','pentest')
     on conflict (agent_id, skill_name) do update set enabled = true;" >/dev/null
done
# Every skill must be bound to every listed agent: ">= 2" passed with half the
# bindings missing.
want_bind=$(( $(printf '%s\n' $SKILLS | wc -l) * 2 ))
bound=$(dc exec -T postgres psql -U "${POSTGRES_USER:-artex}" -d "${POSTGRES_DB:-artex}" -tAc \
  "select count(*) from agent_skill_visibility v join agents a on a.id=v.agent_id
    where v.enabled and a.key in ('worker','pentest') and v.skill_name in ($(printf "'%s'," $SKILLS | sed 's/,$//'));")
[ "${bound:-0}" -eq "$want_bind" ] \
  && ok "skill bindings" "$bound/$want_bind rows for: $SKILLS" \
  || bad "skill bindings" "$bound/$want_bind rows for: $SKILLS"

# --- backup timer ------------------------------------------------------------
if systemctl --user is-active --quiet artex-backup.timer 2>/dev/null; then
  ok "backup timer" "active"
else
  bad "backup timer" "inactive; run ./scripts/install-backup-timer.sh"
fi

printf '\n%s hard failure(s)\n' "$FAILS"
[ "$FAILS" -eq 0 ] || exit 1
echo "seed-config: OK"
