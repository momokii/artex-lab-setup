#!/usr/bin/env bash
# Headless task run: create a task, approve its scope, wait for a terminal state,
# then export the findings report. This is the "CLI" path ARTEX does not ship —
# the panel only has a server binary (cmd/artex has no subcommands), so every
# operation here is the same HTTP API the web UI uses.
#
# SCOPE GUARD (the reason this script is not a thin curl wrapper): approving a
# scope is what gives the sandbox proxy egress. A script that approves whatever
# `--target` it is handed turns "operator-approved" into "whatever the caller
# typed", which is how a lab scan becomes a scan of the host or the tailnet.
# So:
#   * only hosts in ARTEX_LAB_ALLOWED_HOSTS (default: juice-shop) are approved;
#   * any other host needs an explicit --allow-host on the command line;
#   * Tailscale/CGNAT, loopback, link-local, multicast and IPv6 are refused in
#     every normal run.
#   * The single exception is `--allow-tailnet`, which only accepts THIS host's
#     own tailscale0 address (never another tailnet peer) and is meant for an
#     owner assessing their own service. It prints a banner and records the
#     reason in the scope row, so the exemption is visible in the audit trail.
#
# Usage:
#   ./scripts/artex-run.sh --target http://juice-shop:3000 \
#       [--goal TEXT] [--timeout 1800] [--out DIR] [--cidr IP/32] [--allow-host H]
#
# Exit codes: 0 report exported · 1 setup/API failure · 2 no findings (report
# still exported).
set -euo pipefail
# shellcheck source=lib/compose.sh
. "$(dirname "${BASH_SOURCE[0]}")/lib/compose.sh"
enter_lab

TARGET=""
CIDR_OVERRIDE=""
GOAL="Find confirmed web vulnerabilities (OWASP Top 10) and back each finding with the captured request and response. Stay strictly on the given host; never touch any other host, IP or domain."
TIMEOUT=1800
OUT="$LAB/reports"
ALLOWED="${ARTEX_LAB_ALLOWED_HOSTS:-juice-shop}"
ALLOW_HOSTS=()
TASK_NAME=""
NO_REAP=0
ALWAYS_PLAN=0
RENDER_ONLY=0
GOAL_FILE=""
ALLOW_TAILNET=0

while [ $# -gt 0 ]; do
  case "$1" in
    --target) TARGET="${2:?--target needs a URL}"; shift 2 ;;
    --goal) GOAL="${2:?--goal needs text}"; shift 2 ;;
    --goal-file) GOAL_FILE="${2:?--goal-file needs a path}"; shift 2 ;;
    --timeout) TIMEOUT="${2:?--timeout needs seconds}"; shift 2 ;;
    --out) OUT="${2:?--out needs a path}"; shift 2 ;;
    --cidr) CIDR_OVERRIDE="${2:?--cidr needs a value like 172.29.0.2/32}"; shift 2 ;;
    --allow-host) ALLOW_HOSTS+=("${2:?--allow-host needs a host}"); shift 2 ;;
    --name) TASK_NAME="${2:?--name needs text}"; shift 2 ;;
    --allow-tailnet) ALLOW_TAILNET=1; shift ;;
    --no-reap) NO_REAP=1; shift ;;
    --always-plan) ALWAYS_PLAN=1; shift ;;
    --render-only) RENDER_ONLY=1; shift ;;
    -h|--help) sed -n '2,24p' "$0"; exit 0 ;;
    *) die "unknown argument: $1" ;;
  esac
done

[ -n "$TARGET" ] || die "FAIL: --target is required (e.g. http://juice-shop:3000)"

# enter_lab() moved us into artex/, so a relative --out written by the caller
# would land inside the pinned checkout. Anchor it to the lab root instead.
case "$OUT" in
  /*) : ;;
  *) OUT="$LAB/${OUT#./}" ;;
esac

# A goal file keeps long comprehensive goals reviewable (and diffable) instead of
# hiding them inside a command line. {{TARGET}} is substituted.
if [ -n "$GOAL_FILE" ]; then
  # enter_lab already moved into artex/, so a path the caller wrote relative to
  # the lab root ("scripts/goals/...") is resolved against $LAB as a fallback.
  if [ ! -f "$GOAL_FILE" ] && [ -f "$LAB/$GOAL_FILE" ]; then
    GOAL_FILE="$LAB/$GOAL_FILE"
  fi
  [ -f "$GOAL_FILE" ] || die "FAIL: --goal-file not found: $GOAL_FILE"
  GOAL=$(TARGET="$TARGET" python3 - "$GOAL_FILE" <<'PY'
import os, pathlib, re, sys
text = pathlib.Path(sys.argv[1]).read_text(encoding="utf-8")
# Use the fenced "## Goal text" section when the file is a template with prose.
m = re.search(r"^## Goal text\s*$(.*?)(?=^## |\Z)", text, flags=re.M | re.S)
body = m.group(1) if m else text
body = re.sub(r"^```.*$", "", body, flags=re.M)
print(body.replace("{{TARGET}}", os.environ["TARGET"]).strip())
PY
) || die "FAIL: could not render $GOAL_FILE"
fi
case "$TIMEOUT" in
  ''|*[!0-9]*) die "FAIL: --timeout must be a positive integer (seconds)" ;;
esac
[ "$TIMEOUT" -ge 60 ] || die "FAIL: --timeout must be at least 60 seconds"

# Render-only: prove a goal *template* renders without touching the target or
# the API. This runs BEFORE the auto-append below, otherwise every template would
# look like it names the target and the check would be meaningless.
if [ "$RENDER_ONLY" = "1" ]; then
  present=$(case "$GOAL" in *"$TARGET"*) echo yes ;; *) echo no ;; esac)
  printf 'goal_chars=%s\ntarget_present=%s\n---\n%s\n' "${#GOAL}" "$present" "$GOAL"
  # A template that drops the target would be rejected by the server's goal gate;
  # fail here instead of reporting a green render.
  [ "$present" = "yes" ] || die "FAIL: rendered goal does not contain the target $TARGET (add {{TARGET}} to the template)"
  exit 0
fi

# The server rejects a goal that names no target (`goal names no target: include
# the URL/host/IP/path under test`), so the target is always part of the goal.
case "$GOAL" in
  *"$TARGET"*) : ;;
  *) GOAL="$GOAL Target under test: $TARGET. Do not touch any other host." ;;
esac

UI=$(ui_url)
require_ui_ready "$UI"

# Docker address pools are finite and the runner does not remove per-task
# networks when a task settles. Without this, after ~30 tasks every new task
# pauses with "all predefined address pools have been fully subnetted".
# reap.sh only touches objects whose task is already terminal, so a running task
# is never disturbed.
if [ "${NO_REAP:-0}" != "1" ] && [ -x "$LAB/scripts/reap.sh" ]; then
  REAP_OUT=$(ARTEX_TAILNET="${ARTEX_TAILNET:-0}" "$LAB/scripts/reap.sh" --apply 2>&1 || true)
  printf '%s\n' "$REAP_OUT" | grep -E '^Reaped [1-9]' || true
fi
JWT_FILE="$LAB/.lab-jwt"
[ -f "$JWT_FILE" ] || die "FAIL: no session at $JWT_FILE; run scripts/api-setup.sh first (or log in and paste the token there)"
JWT=$(cat "$JWT_FILE")

HOST=$(python3 -c 'import sys,urllib.parse as u;print(u.urlparse(sys.argv[1]).hostname or sys.argv[1])' "$TARGET")
[ -n "$HOST" ] || die "FAIL: cannot parse a host out of $TARGET"

# --- scope guard -----------------------------------------------------------
OWN_TAILNET_ADDR=""
if [ "$ALLOW_TAILNET" -eq 1 ]; then
  OWN_TAILNET_ADDR=$(ip -4 -o addr show tailscale0 2>/dev/null | awk '{print $4}' | cut -d/ -f1)
  [ -n "$OWN_TAILNET_ADDR" ] || die "FAIL: --allow-tailnet needs a tailscale0 interface on this host"
fi

host_allowed=0
for h in $ALLOWED "${ALLOW_HOSTS[@]}"; do
  [ "$h" = "$HOST" ] && host_allowed=1
done
# Only the exact own-tailnet host is auto-approved. Anything else still has to
# pass the allowlist, so the flag cannot be used as a blanket bypass.
if [ -n "$OWN_TAILNET_ADDR" ] && [ "$HOST" = "$OWN_TAILNET_ADDR" ]; then
  host_allowed=1
fi
if [ "$host_allowed" -ne 1 ]; then
  die "FAIL: host '$HOST' is not in the lab allowlist (ARTEX_LAB_ALLOWED_HOSTS='$ALLOWED').
Approve it explicitly if that is intended:  --allow-host $HOST
HANDOFF rule: scope must not go outside the lab target."
fi
if [ "${#ALLOW_HOSTS[@]}" -gt 0 ]; then
  echo "WARN:     extra host(s) approved on the command line: ${ALLOW_HOSTS[*]}" >&2
fi

# The sandbox proxy denies private destinations unless the exact address is in
# scope, and a lab target lives on a private docker network. Resolving with the
# host resolver is not enough: a compose service name like "juice-shop" only
# exists inside the docker network, so getent on the host fails and the run then
# burns a full budget on denied requests (seen: task 5, 68 calls, 0 findings).
if [ -n "$CIDR_OVERRIDE" ]; then
  case "$CIDR_OVERRIDE" in
    */32) : ;;
    *) die "FAIL: --cidr must be a single address (/32), got '$CIDR_OVERRIDE'" ;;
  esac
  IP="${CIDR_OVERRIDE%/32}"
  python3 -c 'import ipaddress,sys;ipaddress.ip_address(sys.argv[1])' "$IP" 2>/dev/null \
    || die "FAIL: --cidr address is not a valid IP: $IP"
else
  IP=$(resolve_private_ip "$HOST") \
    || die "FAIL: cannot resolve '$HOST' from the host or from any running container.
Give the address explicitly: --cidr <ip>/32
Without it the sandbox proxy denies every private destination and the task burns
its whole budget on rejected requests."
  CIDR_OVERRIDE="$IP/32"
fi

if reason=$(blocked_address_reason "$IP"); [ -n "$reason" ]; then
  if [ "$ALLOW_TAILNET" -eq 1 ] && [ -n "$OWN_TAILNET_ADDR" ] && [ "$IP" = "$OWN_TAILNET_ADDR" ]; then
    cat >&2 <<EOF
WARN:     ===============================================================
WARN:     --allow-tailnet: approving THIS host's own tailnet address ($IP).
WARN:     egress to it will be ALLOWED. Only do this for a service you own.
WARN:     Prefer a lab copy: a sandboxed worker is not a read-only client.
WARN:     ===============================================================
EOF
  else
    die "FAIL: refusing to approve $IP ($reason).
The scope guard blocks Tailscale/CGNAT, loopback, link-local and IPv6 in every
profile. The only exception is --allow-tailnet for this host's own tailscale0
address ($IP != ${OWN_TAILNET_ADDR:-none}).
Scan only the isolated lab network."
  fi
fi

echo "UI:       $UI"
echo "Target:   $TARGET  (host=$HOST ip=$IP)"
echo "Timeout:  ${TIMEOUT}s"

WORK=$(mktemp -d); trap 'rm -rf "$WORK"' EXIT
mkdir -p "$OUT"; chmod 700 "$OUT"
curl_auth_conf "$WORK/auth.conf" "$JWT"

api() { # method path [body-file]
  local method="$1" path="$2" body="${3:-}"
  local args=(-sS --max-time 120 -o "$WORK/resp" -w '%{http_code}' -X "$method"
              -K "$WORK/auth.conf" -H 'Content-Type: application/json')
  [ -n "$body" ] && args+=(--data-binary "@$body")
  local code attempt=0
  for attempt in 1 2 3; do
    code=$(curl "${args[@]}" "$UI$path" || echo 000)
    # Reads retry on a transient 5xx/network error; writes fail fast so a retry
    # cannot duplicate a side effect.
    if [ "$method" = "GET" ] && { [ "$code" = "000" ] || [ "$code" -ge 500 ]; }; then
      sleep $((attempt * 2))
      continue
    fi
    break
  done
  if [ "$code" -ge 400 ]; then
    echo "FAIL: $method $path -> HTTP $code (after $attempt attempt(s))" >&2
    head -c 300 "$WORK/resp" >&2; echo >&2
    exit 1
  fi
}

TARGET="$TARGET" GOAL="$GOAL" TIMEOUT="$TIMEOUT" TASK_NAME="$TASK_NAME" ALWAYS_PLAN="$ALWAYS_PLAN" python3 - "$WORK/task.json" <<'PY'
import json, os, pathlib, sys
body = {
    "description": f"Headless run against {os.environ['TARGET']}",
    "goal": os.environ["GOAL"],
    "timeout_seconds": int(os.environ["TIMEOUT"]),
}
# The planner skips edge rounds while work is in flight ("quiet: goals
# unchanged"), and the round that proves goals from facts is the one that gets
# skipped when the deadline hits. --always-plan forces every edge round to plan.
if os.environ.get("ALWAYS_PLAN") == "1":
    body["plan_quiet_mode"] = False
if os.environ.get("TASK_NAME"):
    body["name"] = os.environ["TASK_NAME"]
pathlib.Path(sys.argv[1]).write_text(json.dumps(body))
PY
api POST /api/tasks "$WORK/task.json"
TID=$(python3 -c 'import json,sys;print(json.load(open(sys.argv[1]))["id"])' "$WORK/resp")
echo "Task:     $TID"

# Scope before the planner can dispatch: an unapproved scope means the worker's
# egress proxy denies every call.
for pair in "subdomain:$HOST" "cidr:$CIDR_OVERRIDE"; do
  kind=${pair%%:*}; value=${pair#*:}
  KIND="$kind" VALUE="$value" ALLOW_TAILNET="$ALLOW_TAILNET" python3 - "$WORK/scope.json" <<'PY'
import json, os, pathlib, sys
pathlib.Path(sys.argv[1]).write_text(json.dumps({
    "kind": os.environ["KIND"], "value": os.environ["VALUE"],
    "reason": ("headless run: operator-authorized exemption (--allow-tailnet), own service"
               if os.environ.get("ALLOW_TAILNET") == "1" else
               "headless run: host passed the allowlist and address guard"),
}))
PY
  api POST "/api/tasks/$TID/scope" "$WORK/scope.json"
  echo "Scope:    $kind=$value (operator-approved by this script)"
done

echo "Waiting for a terminal state..."
deadline=$(( $(date +%s) + TIMEOUT + 120 ))
status=""
while :; do
  api GET "/api/tasks/$TID"
  status=$(python3 -c 'import json,sys;print(json.load(open(sys.argv[1])).get("status",""))' "$WORK/resp")
  case "$status" in
    # ARTEX reports a finished task as "done" (not "completed"); leaving it out
    # made this loop wait out the full deadline on a successful run.
    done|completed|timeout|failed|cancelled) break ;;
    paused) echo "note:     task is paused (sandbox runner unavailable or an operator pause); waiting" >&2 ;;
  esac
  if [ "$(date +%s)" -gt "$deadline" ]; then
    echo "WARN:     task still '$status' after the deadline; exporting whatever exists" >&2
    status="$status (deadline exceeded)"
    break
  fi
  sleep 10
done
# "timeout" is ARTEX's label for a force-settled run; it does not mean the
# deadline expired. Say which it was, and how much work was still open, so the
# result is not misread as a crash.
if [ "$status" = "timeout" ]; then
  api GET "/api/tasks/$TID/goals"
  GOALS=$(python3 -c '
import json, sys
d = json.load(open(sys.argv[1]))
rows = d.get("goals", d) if isinstance(d, dict) else d
met = sum(1 for g in rows if (g.get("state") or "") == "met")
open_ = sum(1 for g in rows if (g.get("state") or "") == "open")
print(f"{met} met, {open_} open")
' "$WORK/resp" 2>/dev/null || echo "unknown")
  echo "Status:   timeout (force-settled: budget or deadline; goals $GOALS)"
else
  echo "Status:   $status"
fi

# Egress audit: a deny here explains a zero-finding run without guessing.
AUDIT=$(dc exec -T artex-runner sh -c "cat /app/data/egress-audit/$TID/egress.jsonl 2>/dev/null" || true)
if [ -n "$AUDIT" ]; then
  printf '%s' "$AUDIT" | python3 -c '
import collections, json, sys
c = collections.Counter()
for line in sys.stdin:
    try:
        o = json.loads(line)
    except ValueError:
        continue
    c[o.get("decision", "?")] += 1
print("Egress:   " + ", ".join(f"{k}={v}" for k, v in sorted(c.items())))
' || true
fi

api GET "/api/exploration/findings?task=$TID"
FCOUNT=$(python3 -c '
import json, sys
d = json.load(open(sys.argv[1]))
rows = d.get("items") if isinstance(d, dict) else d
print(len(rows or []))
' "$WORK/resp")
echo "Findings: $FCOUNT"

api GET "/api/llm/records/by-model?task=$TID" || true
python3 - "$WORK/resp" <<'PY' 2>/dev/null || true
import json, sys
try:
    d = json.load(open(sys.argv[1]))
except Exception:
    raise SystemExit(0)
for m in d.get("models", []):
    print(f"Tokens:   {m['model']} calls={m['calls']} in={m['input_tokens']} "
          f"out={m['output_tokens']} cache_read={m.get('cache_read_tokens', 0)}")
PY

stamp=$(date -u +%Y%m%d-%H%M%SZ)
report="$OUT/task-${TID}-${stamp}.md.zip"
# scope=filtered + task_id: `scope=all` ignores every filter, so it exports every
# finding in the database instead of this task's (observed: 10 files for a task
# with 6 findings, because an earlier task's 4 were included too).
code=$(curl -sS --max-time 180 -o "$report" -w '%{http_code}' -K "$WORK/auth.conf" \
  "$UI/api/exploration/findings/export?format=md-zip&scope=filtered&task_id=$TID")
if [ "$code" != "200" ]; then
  echo "FAIL: export -> HTTP $code" >&2
  exit 1
fi
chmod 600 "$report"
echo "Report:   $report ($(du -h "$report" | cut -f1))"

if [ "$FCOUNT" = "0" ]; then
  echo "Task finished with no findings; report still exported for the transcript." >&2
  exit 2
fi
echo "OK"
