#!/usr/bin/env bash
# doctor.sh — does this deployment match the reference, value by value?
#
# Reads verify/parity.json and checks the live deployment: pinned source, .env,
# container environment, settings API, agents, LLM profile, skill bindings, backup
# timer, and the two lab gates (verify.sh, readiness.sh).
#
# Exit 0 = parity. Any mismatch prints FAIL with the command that fixes it.
#
# Usage: ./verify/doctor.sh            (add ARTEX_TAILNET=1 for the tailnet profile)
set -euo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO="$(cd "$HERE/.." && pwd)"
ARTEX_DIR="$REPO/artex"
PARITY="$HERE/parity.json"

PASS=0
FAIL=0
ok()  { printf 'PASS  %-30s %s\n' "$1" "$2"; PASS=$((PASS+1)); }
bad() { printf 'FAIL  %-30s %s\n' "$1" "$2"; FAIL=$((FAIL+1)); printf '      fix: %s\n' "$3"; }

[ -f "$PARITY" ] || { echo "FAIL: missing $PARITY" >&2; exit 1; }
[ -d "$ARTEX_DIR" ] || { echo "FAIL: no artex/ checkout; run ./scripts/bootstrap.sh" >&2; exit 1; }

# shellcheck source=../scripts/lib/compose.sh
. "$ARTEX_DIR/../scripts/lib/compose.sh" 2>/dev/null || {
  echo "FAIL: scripts/lib/compose.sh missing" >&2; exit 1
}
cd "$ARTEX_DIR"
# compose.sh computed LAB from its own path; this repo is the deployment root.
# Exported because the sourced helpers read it (hence "used externally").
export LAB="$REPO"

parity() { python3 - "$PARITY" "$@" <<'PY'
import json, sys
doc = json.load(open(sys.argv[1]))
cur = doc
for part in sys.argv[2].split("."):
    cur = cur[int(part)] if isinstance(cur, list) else cur[part]
# bools print as true/false to match the JSON file; scalars as-is.
print("true" if cur is True else "false" if cur is False else json.dumps(cur) if isinstance(cur, (list, dict)) else cur)
PY
}

# --- 1. pinned source -------------------------------------------------------
want_commit=$(parity artex.commit)
got_commit=$(git rev-parse HEAD)
[ "$got_commit" = "$want_commit" ] \
  && ok "source commit" "$(git rev-parse --short HEAD)" \
  || bad "source commit" "got ${got_commit:0:9}" "rm -rf artex && ./scripts/bootstrap.sh"

want_tag=$(parity artex.tag)
got_tag=$(git describe --tags --exact-match 2>/dev/null || echo none)
[ "$got_tag" = "$want_tag" ] \
  && ok "source tag" "$got_tag" \
  || bad "source tag" "got $got_tag" "rm -rf artex && ./scripts/bootstrap.sh"

dirty=$(git status --porcelain | wc -l)
[ "$dirty" -eq 0 ] \
  && ok "source tree" "clean" \
  || bad "source tree" "$dirty modified/untracked file(s)" "git -C artex checkout -- . && git -C artex clean -fd"

# --- 2. .env values and modes ----------------------------------------------
mode=$(stat -c '%a' .env 2>/dev/null || echo missing)
[ "$mode" = "600" ] && ok ".env mode" "600" || bad ".env mode" "$mode" "chmod 600 artex/.env"

for key in $(parity env | python3 -c 'import json,sys;print(" ".join(json.load(sys.stdin).keys()))'); do
  want=$(parity "env.$key")
  got=$(grep -E "^$key=" .env | tail -1 | cut -d= -f2-)
  [ "$got" = "$want" ] \
    && ok "env $key" "$got" \
    || bad "env $key" "got '${got:-unset}' want '$want'" "edit artex/.env: $key=$want"
done

# --- 3. compose version -----------------------------------------------------
min_v=$(parity compose.min_version)
have_v=$(docker compose version --short 2>/dev/null || echo 0)
ver_ok=$(python3 - "$have_v" "$min_v" <<'PY'
import sys
def t(v):
    return tuple(int(x) for x in v.split("-")[0].split(".")[:3] if x.isdigit())
print("yes" if t(sys.argv[1]) >= t(sys.argv[2]) else "no")
PY
)
[ "$ver_ok" = "yes" ] && ok "compose version" "$have_v >= $min_v" \
  || bad "compose version" "$have_v < $min_v" "upgrade docker compose; !override needs >= $min_v"

# --- 4. running stack -------------------------------------------------------
if ! docker ps --format '{{.Names}}' | grep -qx 'artex-artex-1'; then
  bad "stack" "artex-artex-1 not running" "./scripts/up.sh"
else
  ok "stack" "artex-artex-1 running"
fi

# --- 5. container environment ----------------------------------------------
for key in ARTEX_SANDBOX ARTEX_NOISE_PROFILE ARTEX_DNS_RESOLVERS ARTEX_TASK_BUDGET_TOKENS ARTEX_INTENT_BUDGET_TOKENS ARTEX_INTENT_BUDGET_TURNS; do
  want=$(parity "env.$key")
  got=$(docker exec artex-artex-1 printenv "$key" 2>/dev/null | tr -d '[:space:]' || true)
  [ "$got" = "$want" ] \
    && ok "container $key" "$got" \
    || bad "container $key" "got '${got:-unset}' want '$want'" "set $key in artex/.env and run ./scripts/up.sh"
done

# --- 6. session -------------------------------------------------------------
UI=$(ui_url)
JWT_FILE="$REPO/.lab-jwt"
if [ -f "$JWT_FILE" ]; then
  umask 077
  AUTH=$(mktemp); printf 'header = "Authorization: Bearer %s"\n' "$(cat "$JWT_FILE")" > "$AUTH"
  code=$(curl -sS --max-time 8 -o /dev/null -w '%{http_code}' -K "$AUTH" "$UI/api/settings" 2>/dev/null || echo 000)
  if [ "$code" != "200" ]; then
    rm -f "$AUTH"
    bad "api session" "HTTP $code" "ARTEX_TAILNET=${ARTEX_TAILNET:-0} ./scripts/api-setup.sh"
    printf '\n%s PASS, %s FAIL (stopped: no session)\n' "$PASS" "$FAIL"
    exit 1
  fi
else
  bad "api session" "no .lab-jwt" "ARTEX_TAILNET=${ARTEX_TAILNET:-0} ./scripts/api-setup.sh"
  printf '\n%s PASS, %s FAIL (stopped: no session)\n' "$PASS" "$FAIL"
  exit 1
fi

# --- 7. settings ------------------------------------------------------------
curl -sS --max-time 8 -o /tmp/doc-settings.json -K "$AUTH" "$UI/api/settings" 2>/dev/null || true
for key in workers llm_pool_enabled llm_pool_bind_fallback; do
  want=$(parity "settings.$key")
  got=$(python3 -c 'import json,sys;d=json.load(open(sys.argv[1]));v=d.get(sys.argv[2]);print(str(v).lower() if isinstance(v,bool) else v)' /tmp/doc-settings.json "$key" 2>/dev/null || echo "")
  [ "$got" = "$want" ] \
    && ok "settings $key" "$got" \
    || bad "settings $key" "got '$got' want '$want'" "ARTEX_TAILNET=${ARTEX_TAILNET:-0} ./scripts/seed-config.sh"
done

# --- 8. agents --------------------------------------------------------------
want_rs=$(parity agents.run_seconds)
pg() { dc exec -T postgres psql -U "${POSTGRES_USER:-artex}" -d "${POSTGRES_DB:-artex}" -tAc "$1" 2>/dev/null | tr -d '[:space:]'; }
for key in $(parity agents.keys | tr -d '[]",'); do
  got=$(pg "select run_seconds from agents where key='$key';")
  [ "$got" = "$want_rs" ] \
    && ok "agent $key.run_seconds" "$got" \
    || bad "agent $key.run_seconds" "got '${got:-?}' want '$want_rs'" "ARTEX_TAILNET=${ARTEX_TAILNET:-0} ./scripts/seed-config.sh"
done

# --- 9. LLM profile --------------------------------------------------------
curl -sS --max-time 8 -o /tmp/doc-profiles.json -K "$AUTH" "$UI/api/llm/profiles" 2>/dev/null || true
for key in rate_per_second rate_per_minute context_window_k max_tokens; do
  want=$(parity "llm.$key")
  got=$(python3 -c '
import json,sys
d=json.load(open(sys.argv[1])); rows=d if isinstance(d,list) else d.get("profiles",d)
me=[p for p in rows if p.get("is_default")] or rows
print(me[0].get(sys.argv[2]))' /tmp/doc-profiles.json "$key" 2>/dev/null || echo "")
  [ "$got" = "$want" ] \
    && ok "llm $key" "$got" \
    || bad "llm $key" "got '${got:-?}' want '$want'" "ARTEX_TAILNET=${ARTEX_TAILNET:-0} ./scripts/seed-config.sh"
done
hdr=$(python3 -c '
import json,sys
d=json.load(open(sys.argv[1])); rows=d if isinstance(d,list) else d.get("profiles",d)
me=[p for p in rows if p.get("is_default")] or rows
print(me[0].get("session_header_key") or "")' /tmp/doc-profiles.json 2>/dev/null || echo "")
base_url=$(python3 -c '
import json,sys
d=json.load(open(sys.argv[1])); rows=d if isinstance(d,list) else d.get("profiles",d)
me=[p for p in rows if p.get("is_default")] or rows
print(me[0].get("base_url") or "")' /tmp/doc-profiles.json 2>/dev/null || echo "")
case "$base_url" in
  *opencode.ai*)
    [ "$hdr" = "x-opencode-session" ] \
      && ok "llm session header" "$hdr" \
      || bad "llm session header" "'${hdr:-none}' for an OpenCode URL" "ARTEX_TAILNET=${ARTEX_TAILNET:-0} ./scripts/api-setup.sh" ;;
  *) ok "llm session header" "${hdr:-none} (not an OpenCode URL)" ;;
esac

# --- 10. skill bindings -----------------------------------------------------
skill_names=$(parity skills.names | tr -d '[]",')
skill_agents=$(parity skills.agents | tr -d '[]",')
skill_checks=0
for sk in $skill_names; do
  for ag in $skill_agents; do
    skill_checks=$((skill_checks+1))
    n=$(pg "select count(*) from agent_skill_visibility v join agents a on a.id=v.agent_id where a.key='$ag' and v.skill_name='$sk' and v.enabled;")
    [ "${n:-0}" -ge 1 ] \
      && ok "skill $sk@$ag" "bound" \
      || bad "skill $sk@$ag" "not bound" "ARTEX_TAILNET=${ARTEX_TAILNET:-0} ./scripts/seed-config.sh"
  done
done
# A zero-iteration loop used to report parity for skills that were never checked.
[ "$skill_checks" -gt 0 ] \
  || bad "skills" "parity lists no skills to check" "fix verify/parity.json: skills.names/agents"

# --- 11. backup timer and retention ----------------------------------------
want_timer=$(parity backup.timer)
if systemctl --user is-active --quiet "$want_timer" 2>/dev/null; then
  ok "backup timer" "$want_timer active"
else
  bad "backup timer" "inactive" "./scripts/install-backup-timer.sh"
fi
want_keep=$(parity backup.keep)
if systemctl --user cat "$want_timer" 2>/dev/null | grep -q -- "--keep $want_keep --prune" || \
   systemctl --user cat "${want_timer%.timer}.service" 2>/dev/null | grep -q -- "--keep $want_keep --prune"; then
  ok "backup retention" "--keep $want_keep --prune"
else
  bad "backup retention" "unit does not pass --keep $want_keep --prune" "./scripts/install-backup-timer.sh (after updating scripts/systemd/)"
fi

rm -f "$AUTH" /tmp/doc-settings.json /tmp/doc-profiles.json

# --- 11b. provider key present for the configured provider -----------------
prov=$(grep -E '^ARTEX_LLM_PROVIDER=' .env | cut -d= -f2-); prov=${prov:-anthropic}
case "$prov" in
  anthropic)
    v=$(grep -E '^ANTHROPIC_API_KEY=.+' .env || true)
    [ -n "$v" ] && ok "provider key" "ANTHROPIC_API_KEY set (provider=anthropic)" \
      || bad "provider key" "provider=anthropic but ANTHROPIC_API_KEY is empty" "edit artex/.env" ;;
  openai|openai-responses)
    v=$(grep -E '^OPENAI_API_KEY=.+' .env || true)
    [ -n "$v" ] && ok "provider key" "OPENAI_API_KEY set (provider=$prov)" \
      || bad "provider key" "provider=$prov but OPENAI_API_KEY is empty" "edit artex/.env" ;;
  ollama) ok "provider key" "keyless (provider=ollama)" ;;
  *) bad "provider key" "unknown ARTEX_LLM_PROVIDER='$prov'" "set anthropic|openai|openai-responses|ollama" ;;
esac

# --- 11c. secret file modes -------------------------------------------------
kmode=$(stat -c '%a' keys 2>/dev/null || echo missing)
[ "$kmode" = "700" ] && ok "keys/ mode" "700" || bad "keys/ mode" "$kmode" "chmod 700 artex/keys"
for f in .lab-jwt .lab-admin-password; do
  [ -e "$REPO/$f" ] || continue
  m=$(stat -c '%a' "$REPO/$f")
  [ "$m" = "600" ] && ok "$f mode" "600" || bad "$f mode" "$m" "chmod 600 $f"
done

# --- 11d. a restorable snapshot exists --------------------------------------
newest=""
for d in "$REPO"/backups/[0-9]*Z; do
  [ -f "$d/postgres.dump" ] && [ -f "$d/SHA256SUMS" ] && newest=$(basename "$d")
done
[ -n "$newest" ] && ok "backup snapshot" "$newest (dump + checksums)" \
  || bad "backup snapshot" "none complete" "./scripts/backup.sh"

# --- 12. the two lab gates --------------------------------------------------
if out=$(ARTEX_TAILNET="${ARTEX_TAILNET:-0}" "$REPO/scripts/verify.sh" 2>&1); then
  ok "verify.sh" "$(printf '%s' "$out" | tail -1)"
else
  bad "verify.sh" "$(printf '%s' "$out" | tail -1)" "./scripts/verify.sh"
fi
if out=$(ARTEX_TAILNET="${ARTEX_TAILNET:-0}" "$REPO/scripts/readiness.sh" 2>&1); then
  ok "readiness.sh" "$(printf '%s' "$out" | tail -1)"
else
  bad "readiness.sh" "$(printf '%s' "$out" | grep -m1 '^FAIL')" "./scripts/readiness.sh"
fi

printf '\ndoctor: %s PASS, %s FAIL\n' "$PASS" "$FAIL"
[ "$FAIL" -eq 0 ] || exit 1
echo "doctor: parity OK ($PASS checks)"
