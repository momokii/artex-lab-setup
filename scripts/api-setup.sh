#!/usr/bin/env bash
# One-shot lab bootstrap over the ARTEX HTTP API: set the admin password from the
# setup token, log in, create the OpenCode Go LLM profile (which needs the
# x-opencode-session header), and run the profile's connection test.
#
# Secrets handling: the setup token, the admin password and the API key never
# appear in argv (world-readable via ps) and never in a fixed-path temp file.
# All scratch files live in a 0700 mktemp dir and are removed on exit.
set -euo pipefail
# shellcheck source=lib/compose.sh
. "$(dirname "${BASH_SOURCE[0]}")/lib/compose.sh"
enter_lab

umask 077
WORK=$(mktemp -d)
trap 'rm -rf "$WORK"' EXIT

UI=$(ui_url)
PW_FILE="$LAB/.lab-admin-password"
JWT_FILE="$LAB/.lab-jwt"

say() { printf '%s\n' "$*"; }
# post PATH BODY_FILE [AUTH] — body always comes from a file, never argv.
post() {
  local path="$1" body="$2" auth="${3:-}"
  if [ -n "$auth" ]; then
    curl -sS --max-time 60 -o "$WORK/out" -w '%{http_code}' \
      -X POST "$UI$path" -H 'Content-Type: application/json' \
      -K "$WORK/auth.conf" --data-binary "@$body"
  else
    curl -sS --max-time 60 -o "$WORK/out" -w '%{http_code}' \
      -X POST "$UI$path" -H 'Content-Type: application/json' --data-binary "@$body"
  fi
}

for i in $(seq 1 120); do
  code=$(curl -sS -o /dev/null -w '%{http_code}' --max-time 3 "$UI/api/auth/status" 2>/dev/null || true)
  [ "$code" = "200" ] && { say "api: up (http 200) after ${i}s"; break; }
  sleep 2
done
if [ "${code:-}" != "200" ]; then
  probe_other_profile
  die "FAIL: $UI/api/auth/status never answered 200"
fi

STATUS=$(curl -sS --max-time 5 "$UI/api/auth/status")
INIT=$(printf '%s' "$STATUS" | python3 -c 'import json,sys;print(str(json.load(sys.stdin).get("initialized")).lower())')

if [ "$INIT" = "false" ]; then
  TOKEN=$(dc logs --no-log-prefix artex 2>/dev/null \
    | grep -E 'Setup token for the /setup page' | grep -oE '[0-9a-f]{32}' | head -1 || true)
  [ -n "${TOKEN:-}" ] || die "FAIL: setup token not found in the artex log"
  say "setup token: found (not printed)"

  python3 - "$PW_FILE" <<'PY'
import pathlib, secrets, sys
p = pathlib.Path(sys.argv[1])
p.write_text(secrets.token_urlsafe(18))
p.chmod(0o600)
PY
  PW=$(cat "$PW_FILE")
  PW="$PW" TOKEN="$TOKEN" python3 - "$WORK/init.json" <<'PY'
import json, os, sys, pathlib
pathlib.Path(sys.argv[1]).write_text(
    json.dumps({"password": os.environ["PW"], "setup_token": os.environ["TOKEN"]}))
PY
  code=$(post /api/auth/init "$WORK/init.json")
  rm -f "$WORK/init.json"
  say "password init: http $code"
  [ "$code" = "200" ] || { head -c 200 "$WORK/out"; exit 1; }
fi

PW=$(cat "$PW_FILE")
PW="$PW" python3 - "$WORK/login.json" <<'PY'
import json, os, sys, pathlib
pathlib.Path(sys.argv[1]).write_text(
    json.dumps({"username": "ARTEX", "password": os.environ["PW"]}))
PY
code=$(post /api/auth/login "$WORK/login.json")
rm -f "$WORK/login.json"
say "login: http $code"
[ "$code" = "200" ] || { head -c 200 "$WORK/out"; die "FAIL: login rejected"; }
JWT=$(python3 -c 'import json,sys;print(json.load(open(sys.argv[1])).get("token",""))' "$WORK/out")
[ -n "$JWT" ] || die "FAIL: no token in the login response"
curl_auth_conf "$WORK/auth.conf" "$JWT"

# Provider, model and endpoint come from .env: api-setup must not decide which
# model the operator picked (hardcoding them broke HANDOFF step 3).
# Process environment wins over .env, so a one-off run (or a test) can select a
# provider without editing the file.
PROVIDER=${ARTEX_LLM_PROVIDER:-$(env_value ARTEX_LLM_PROVIDER || true)}; PROVIDER=${PROVIDER:-openai}
MODEL=${ARTEX_LLM_MODEL:-$(env_value ARTEX_LLM_MODEL || true)}
if [ -z "$MODEL" ]; then
  case "$FORMAT" in
    anthropic) MODEL="claude-opus-4-8" ;;
    *) MODEL="deepseek-v4.1-flash" ;;
  esac
fi
BASE_URL=${ARTEX_LLM_BASE_URL:-$(env_value ARTEX_LLM_BASE_URL || true)}
SESSION_HDR=""
case "$BASE_URL" in
  *opencode.ai*) SESSION_HDR="x-opencode-session" ;;
esac
case "$PROVIDER" in
  anthropic) FORMAT="anthropic" ;;
  openai|openai-responses|ollama) FORMAT="$PROVIDER" ;;
  *) die "FAIL: ARTEX_LLM_PROVIDER='$PROVIDER' is not anthropic|openai|openai-responses|ollama (set it in .env)" ;;
esac
# Base URL default per format (README: Anthropic has no /v1, OpenAI ends with /v1).
if [ -z "$BASE_URL" ]; then
  case "$FORMAT" in
    anthropic) BASE_URL="https://api.anthropic.com" ;;
    openai) BASE_URL="https://api.openai.com/v1" ;;
    openai-responses) BASE_URL="https://api.openai.com/v1" ;;
  esac
fi
echo "llm profile: provider=$FORMAT model=$MODEL base=${BASE_URL:-<provider default>} session_header=${SESSION_HDR:-none}"

# Re-running this script must not 500 on the unique profile name: look the
# profile up first and send its id so the same call updates instead of inserting.
curl -sS --max-time 20 -o "$WORK/profiles.json" -K "$WORK/auth.conf" \
  "$UI/api/llm/profiles" || true
PID=$(python3 "$LAB/scripts/lib/profile-id.py" \
  "$WORK/profiles.json" "lab-$MODEL" || true)
PID=${PID:-}


RATE_PER_SECOND=$(env_value ARTEX_LLM_RATE_PER_SECOND || true); RATE_PER_SECOND=${RATE_PER_SECOND:-3}
RATE_PER_MINUTE=$(env_value ARTEX_LLM_RATE_PER_MINUTE || true); RATE_PER_MINUTE=${RATE_PER_MINUTE:-120}

case "$FORMAT" in
  anthropic)
    KEY=$(env_value ANTHROPIC_API_KEY || true)
    [ -n "$KEY" ] || die "FAIL: ANTHROPIC_API_KEY is empty in artex/.env (provider=anthropic)" ;;
  ollama)
    KEY="" ;;   # keyless local server
  *)
    KEY=$(env_value OPENAI_API_KEY || true)
    [ -n "$KEY" ] || die "FAIL: OPENAI_API_KEY is empty in artex/.env (provider=$FORMAT)" ;;
esac
PID="$PID" KEY="$KEY" FORMAT="$FORMAT" MODEL="$MODEL" BASE_URL="$BASE_URL" SESSION_HDR="$SESSION_HDR" \
PROFILES_JSON="$WORK/profiles.json" RATE_PER_SECOND="$RATE_PER_SECOND" RATE_PER_MINUTE="$RATE_PER_MINUTE" \
python3 - "$WORK/profile.json" <<'PY'
import json, os, sys, pathlib
body = {
    "name": "lab-" + os.environ["MODEL"],
    "format": os.environ["FORMAT"],
    "model": os.environ["MODEL"],
    "base_url": os.environ["BASE_URL"],
    "api_key": os.environ["KEY"],
    "session_header_key": os.environ["SESSION_HDR"],
    "user_agent": "artex/0.7.1",
    "context_window_k": 1000,
    "max_tokens": 32768,
    "reasoning_effort": "high",
    "streaming": True,
    # A brand-new profile has rate 0, and the readiness gate fails on that.
    "rate_per_second": float(os.environ.get("RATE_PER_SECOND") or 3),
    "rate_per_minute": float(os.environ.get("RATE_PER_MINUTE") or 120),
    "price_input_per_m": 0.15,
    "price_output_per_m": 0.60,
    "price_cache_read_per_m": 0.003,
}
if os.environ.get("PID"):
    body["id"] = int(os.environ["PID"])
    # Preserve tuning the operator set outside this script.
    try:
        d = json.load(open(os.environ["PROFILES_JSON"]))
        rows = d if isinstance(d, list) else d.get("profiles", d)
        me = [p for p in rows if str(p.get("id")) == str(body["id"])]
        if me:
            for k in ("rate_per_second", "rate_per_minute", "price_input_per_m",
                      "price_output_per_m", "price_cache_read_per_m"):
                if me[0].get(k) is not None:
                    body[k] = me[0][k]
    except Exception:
        pass
pathlib.Path(sys.argv[1]).write_text(json.dumps(body))
PY
code=$(post /api/llm/profiles "$WORK/profile.json" "$JWT")
rm -f "$WORK/profile.json"
say "llm profile $([ -n "$PID" ] && echo update || echo create): http $code"
[ "$code" = "200" ] || { head -c 300 "$WORK/out"; exit 1; }
PID=$(python3 -c 'import json,sys;d=json.load(open(sys.argv[1]));print(d.get("id") or (d.get("profile") or {}).get("id") or "")' "$WORK/out")
[ -n "$PID" ] || die "FAIL: profile id missing in the response"
say "llm profile id: $PID"

# Activating is a separate step: saving a profile does not make it the engine's
# active profile, and an inactive profile means every LLM call still goes
# through the env-configured one (which cannot carry the session header).
printf '{"id":%s}' "$PID" > "$WORK/active.json"
say "llm profile activate: http $(post /api/llm/profiles/active "$WORK/active.json" "$JWT")"

printf '{"profile_id":%s}' "$PID" > "$WORK/test.json"
code=$(post /api/llm/test "$WORK/test.json" "$JWT")
say "llm test (stored profile): http $code"
python3 -c 'import json,sys
d=json.load(open(sys.argv[1]))
print("  ok:",d.get("ok"),"| model:",d.get("model"),"| latency_ms:",d.get("latency_ms"),"| err:",str(d.get("error",""))[:160])' "$WORK/out" || head -c 300 "$WORK/out"

printf '%s' "$JWT" > "$JWT_FILE"
chmod 600 "$JWT_FILE"
say "jwt saved to $JWT_FILE (600); admin password at $PW_FILE (600)"
