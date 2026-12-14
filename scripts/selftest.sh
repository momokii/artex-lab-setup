#!/usr/bin/env bash
# Self-test: prove the readiness gate actually fails when the lab is misconfigured.
#
# A gate that never fails is decoration. This script flips two settings, asserts
# the gate goes red, restores them, and asserts the gate goes green again. It also
# proves the goal-template guard rejects a template without {{TARGET}}.
#
# It deliberately does NOT run in readiness.sh: it mutates live configuration, so
# it is a test, not a check. It never starts a task and costs no tokens.
#
# Usage: ARTEX_TAILNET=1 ./scripts/selftest.sh
# Exit: 0 = every expectation held · 1 = at least one did not
set -euo pipefail
# shellcheck source=lib/compose.sh
. "$(dirname "${BASH_SOURCE[0]}")/lib/compose.sh"
enter_lab

PASS=0
FAIL=0
ok()   { printf 'ok    %s\n' "$1"; PASS=$((PASS+1)); }
bad()  { printf 'FAIL  %s\n' "$1"; FAIL=$((FAIL+1)); }

UI=$(ui_url)
require_ui_ready "$UI"
JWT=$(cat "$LAB/.lab-jwt")

WORK=$(mktemp -d); trap 'rm -rf "$WORK"' EXIT
curl_auth_conf "$WORK/auth.conf" "$JWT"

api_check_session() {
  local code
  code=$(curl -sS --max-time 8 -o /dev/null -w '%{http_code}' -K "$WORK/auth.conf" "$UI/api/llm/profiles" 2>/dev/null || echo 000)
  [ "$code" = "200" ] && echo ok || echo "http-$code"
}
# The session is a 7-day JWT (server/auth.go:31). An expired token makes every
# read return 401, and the naive json.load(...).get(...) then crashes with
# "'str' object has no attribute 'get'" — a traceback instead of an instruction.
case "$(api_check_session)" in
  ok) : ;;
  *) die "FAIL: API session is not valid (expired or missing). Refresh it with ./scripts/api-setup.sh" ;;
esac


api_get() { curl -sS --max-time 10 -o "$WORK/out" -w '%{http_code}' -K "$WORK/auth.conf" "$UI$1"; }

# Gate runner: returns the exit code, output stays in $WORK/gate.
run_gate() {
  set +e
  ARTEX_TAILNET="${ARTEX_TAILNET:-1}" "$LAB/scripts/readiness.sh" > "$WORK/gate" 2>&1
  local rc=$?
  set -e
  return "$rc"
}

expect_gate() { # expect_gate <red|green> <label> <pattern>
  local want="$1" label="$2" pattern="${3:-}"
  local rc=0
  run_gate || rc=$?
  if [ "$want" = "red" ]; then
    if [ "$rc" -ne 0 ] && { [ -z "$pattern" ] || grep -q "$pattern" "$WORK/gate"; }; then
      ok "$label → gate merah (exit $rc)"
    else
      bad "$label → gate TIDAK merah (exit $rc)"
      grep -E '^FAIL|readiness' "$WORK/gate" || true
    fi
  else
    if [ "$rc" -eq 0 ]; then
      ok "$label → gate hijau"
    else
      bad "$label → gate masih merah (exit $rc)"
      grep -E '^FAIL' "$WORK/gate" || true
    fi
  fi
}

# --- current state (restored by the trap no matter what) --------------------
PROFILE_ID=$(api_get /api/llm/profiles >/dev/null; python3 -c '
import json
d = json.load(open("'"$WORK"'/out"))
rows = d if isinstance(d, list) else d.get("profiles", d)
ids = [p["id"] for p in rows if p.get("is_default")] or [rows[0]["id"]]
print(ids[0])
')
ORIG_RPS=$(api_get /api/llm/profiles >/dev/null; python3 -c '
import json, sys
d = json.load(open("'"$WORK"'/out"))
rows = d if isinstance(d, list) else d.get("profiles", d)
me = [p for p in rows if p.get("id") == "'"$PROFILE_ID"'"] or rows
print(me[0].get("rate_per_second") or 0)
')
ORIG_POOL=$(api_get /api/settings >/dev/null; python3 -c '
import json
print(str(json.load(open("'"$WORK"'/out")).get("llm_pool_enabled")).lower())
')

# Baseline must be sane BEFORE mutating anything: if the recorded value is 0 or
# unparseable, restoring it would leave the gate permanently red.
case "${ORIG_RPS:-}" in
  ''|0|0.0|*[!0-9.]*) die "FAIL: baseline rate_per_second='${ORIG_RPS:-}' is unusable; fix the profile before running selftest" ;;
esac
case "${ORIG_POOL:-}" in
  true|false) : ;;
  *) die "FAIL: baseline llm_pool_enabled='${ORIG_POOL:-}' is unusable; read /api/settings first" ;;
esac

restore() {
  # Must send the FULL profile: db/config.go:189 UPDATEs every column, so a
  # partial payload ({id, rate_per_second}) would blank model/base_url/name.
  set_profile_rps "$ORIG_RPS" || true
  curl -sS --max-time 10 -o /dev/null -X PUT "$UI/api/settings" \
    -H 'Content-Type: application/json' -K "$WORK/auth.conf" \
    -d "{\"llm_pool_enabled\":$ORIG_POOL}" || true
  # Read back: a restore that silently failed would make the next run look broken.
  now_rps=$(api_get /api/llm/profiles >/dev/null; python3 -c '
import json
d = json.load(open("'"$WORK"'/out"))
rows = d if isinstance(d, list) else d.get("profiles", d)
me = [p for p in rows if str(p.get("id")) == "'"$PROFILE_ID"'"] or rows
print(me[0].get("rate_per_second"))
' 2>/dev/null || echo "")
  now_pool=$(api_get /api/settings >/dev/null; python3 -c '
import json
print(str(json.load(open("'"$WORK"'/out")).get("llm_pool_enabled")).lower())
' 2>/dev/null || echo "")
  [ "${now_rps//[0.]/}" = "${ORIG_RPS//[0.]/}" ] \
    || bad "restore: rate_per_second='${now_rps:-?}' != baseline '$ORIG_RPS'"
  [ "${now_pool:-}" = "$ORIG_POOL" ] \
    || bad "restore: llm_pool_enabled='${now_pool:-?}' != baseline '$ORIG_POOL'"
}

# The summary and the exit code are produced HERE, after restore, so a failed
# restore cannot be hidden behind an earlier "0 failed" line.
cleanup() {
  local rc=$?
  trap '' INT TERM   # a second Ctrl-C must not interrupt the restore
  restore || true
  rm -rf "$WORK"
  printf '\n%s ok, %s failed\n' "$PASS" "$FAIL"
  [ "$FAIL" -eq 0 ] || rc=1
  exit "$rc"
}
trap cleanup EXIT

set_profile_rps() { # set_profile_rps <value>
  local code
  api_get "/api/llm/profiles" >/dev/null
  # The list endpoint returns id (and a few flags) as strings; the save endpoint
  # wants int64 and rejects them, so coerce before sending. Learned the hard way:
  # this used to fail with HTTP 400 while the test happily continued.
  python3 - "$WORK/out" "$PROFILE_ID" "$1" > "$WORK/prof.json" <<'PY'
import json, sys
d = json.load(open(sys.argv[1]))
rows = d if isinstance(d, list) else d.get("profiles", d)
me = [p for p in rows if str(p.get("id")) == str(sys.argv[2])] or rows
body = dict(me[0])
for drop in ("api_key", "api_key_hint", "proxy_set", "custom_headers_set"):
    body.pop(drop, None)
body["id"] = int(body["id"])
body["rate_per_second"] = float(sys.argv[3])
print(json.dumps(body))
PY
  code=$(curl -sS --max-time 10 -o "$WORK/save.out" -w '%{http_code}' -X POST "$UI/api/llm/profiles" \
    -H 'Content-Type: application/json' -K "$WORK/auth.conf" --data-binary "@$WORK/prof.json")
  if [ "$code" != "200" ]; then
    bad "gagal menyetel rate_per_second=$1 (HTTP $code)"
    head -c 160 "$WORK/save.out"
    printf '\n'
  fi
}

set_pool() { # set_pool <true|false>
  curl -sS --max-time 10 -o /dev/null -X PUT "$UI/api/settings" \
    -H 'Content-Type: application/json' -K "$WORK/auth.conf" -d "{\"llm_pool_enabled\":$1}"
}

echo "== baseline =="
# A red baseline must stop the test before it mutates anything: flipping settings
# on top of an unhealthy lab produced a confusing "4 failed" run whose real cause
# was one leftover container.
if ! run_gate; then
  printf 'FAIL  baseline is already unhealthy; fix these first (no changes made):\n'
  grep -E '^FAIL' "$WORK/gate" | sed 's/^/      /'
  exit 1
fi
ok "konfigurasi saat ini → gate hijau"

echo "== red-green: rate limit =="
set_profile_rps 0
now=$(api_get /api/llm/profiles >/dev/null; python3 -c '
import json
d = json.load(open("'"$WORK"'/out"))
rows = d if isinstance(d, list) else d.get("profiles", d)
me = [p for p in rows if str(p.get("id")) == "'"$PROFILE_ID"'"] or rows
print(me[0].get("rate_per_second"))
')
[ "${now:-x}" = "0" ] && ok "rate_per_second benar-benar 0 (mutasi diterapkan)" \
  || bad "rate_per_second masih ${now:-?}; mutasi tidak diterapkan"
expect_gate red "rate_per_second=0" "llm limit"
set_profile_rps "${ORIG_RPS:-3}"
expect_gate green "rate_per_second dipulihkan"

echo "== red-green: pool =="
set_pool false
expect_gate red "llm_pool_enabled=false" "llm failover"
set_pool "${ORIG_POOL:-true}"
expect_gate green "pool dipulihkan"

echo "== red-green: dispatch math =="
# workers x intent must stay under the wrap-up reserve, otherwise the settling
# drain crosses the hard ceiling and the goal-closing planner round is skipped.
cur_workers=$(api_get /api/settings >/dev/null; python3 -c '
import json
print(json.load(open("'"$WORK"'/out")).get("workers", 3))
')
curl -sS --max-time 10 -o /dev/null -X PUT "$UI/api/settings" \
  -H 'Content-Type: application/json' -K "$WORK/auth.conf" -d '{"workers":12}'
expect_gate red "workers=12 (drain > reserve)" "dispatch math"
curl -sS --max-time 10 -o /dev/null -X PUT "$UI/api/settings" \
  -H 'Content-Type: application/json' -K "$WORK/auth.conf" \
  -d "{\"workers\":${cur_workers:-3}}"
expect_gate green "workers dipulihkan ke ${cur_workers:-3}"

echo "== guard template goal =="
printf '# t\n\n## Goal text\n\nAssess the app.\n' > "$WORK/no-target.md"
set +e
ARTEX_TAILNET="${ARTEX_TAILNET:-1}" "$LAB/scripts/artex-run.sh" --target https://contoh.test \
  --goal-file "$WORK/no-target.md" --render-only > "$WORK/tpl" 2>&1
rc_bad=$?
ARTEX_TAILNET="${ARTEX_TAILNET:-1}" "$LAB/scripts/artex-run.sh" --target https://contoh.test \
  --goal-file "$LAB/scripts/goals/per-class/disclosure.md" --render-only > "$WORK/tpl2" 2>&1
rc_ok=$?
set -e
[ "$rc_bad" -ne 0 ] && ok "template tanpa {{TARGET}} ditolak" || bad "template tanpa target LOLOS (guard mati)"
[ "$rc_ok" -eq 0 ] && ok "template sah diterima" || bad "template sah ditolak"


