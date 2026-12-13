#!/usr/bin/env bash
# Reap per-task containers and networks the sandbox runner leaves behind.
#
# Why this exists: every task gets its own bridge network (artex-task-<id>). The
# runner does not remove them when a task settles by budget or deadline, and the
# Docker address pools are finite. Measured on this host: after ~30 tasks the
# runner failed with
#   create network artex-task-25: HTTP 400: "all predefined address pools have been fully subnetted"
# which makes every new task pause with "sandbox runner unavailable".
#
# Safety: only objects whose task is in a TERMINAL state are removed. A running or
# paused task keeps its containers, so this can run while the stack is up.
#
# Usage:
#   ./scripts/reap.sh            # dry run
#   ./scripts/reap.sh --apply    # delete
set -euo pipefail
# shellcheck source=lib/compose.sh
. "$(dirname "${BASH_SOURCE[0]}")/lib/compose.sh"
enter_lab

APPLY=0
while [ $# -gt 0 ]; do
  case "$1" in
    --apply) APPLY=1; shift ;;
    -h|--help) sed -n '2,17p' "$0"; exit 0 ;;
    *) die "unknown argument: $1" ;;
  esac
done

UI=$(ui_url)
require_ui_ready "$UI"
JWT=$(cat "$LAB/.lab-jwt" 2>/dev/null || true)
[ -n "$JWT" ] || die "FAIL: no session at $LAB/.lab-jwt; run scripts/api-setup.sh first"
WORK=$(mktemp -d); trap 'rm -rf "$WORK"' EXIT
curl_auth_conf "$WORK/auth.conf" "$JWT"

terminal_state() { # task-id -> status | gone | error
  # "gone" (HTTP 404) means the task was deleted, so its containers are orphaned
  # and safe to remove. "error" means the API was unreachable: keep everything.
  local code
  code=$(curl -sS --max-time 10 -o "$WORK/t.json" -w '%{http_code}' -K "$WORK/auth.conf" "$UI/api/tasks/$1" 2>/dev/null || echo 000)
  case "$code" in
    200) python3 -c 'import json,sys
try: print(json.load(open(sys.argv[1])).get("status","") or "unknown")
except Exception: print("unknown")' "$WORK/t.json" ;;
    404) printf 'gone' ;;
    *) printf 'error' ;;
  esac
}

is_terminal() {
  case "$1" in
    done|completed|timeout|failed|cancelled|gone) return 0 ;;
    *) return 1 ;;
  esac
}

echo "Reaping per-task objects ($([ "$APPLY" = 1 ] && echo APPLY || echo 'dry run, add --apply'))"

reaped=0
# Containers carry artex.task=<id>; the runner stamps networks with artex.managed_by.
for cid in $(docker ps -aq --filter label=artex.task 2>/dev/null); do
  tid=$(docker inspect -f '{{index .Config.Labels "artex.task"}}' "$cid" 2>/dev/null || true)
  [ -n "$tid" ] || continue
  state=$(terminal_state "$tid")
  if is_terminal "$state"; then
    name=$(docker inspect -f '{{.Name}}' "$cid" | sed 's|^/||')
    echo "  container $name (task $tid is $state)"
    [ "$APPLY" = 1 ] && { docker rm -f "$cid" >/dev/null 2>&1 && reaped=$((reaped+1)); }
  else
    echo "  keep      container task $tid (state '${state:-unknown}')"
  fi
done

for net in $(docker network ls --filter label=artex.managed_by=artex-runner -q 2>/dev/null); do
  name=$(docker network inspect -f '{{.Name}}' "$net" 2>/dev/null || true)
  case "$name" in
    artex-task-*) tid="${name#artex-task-}" ;;
    *) continue ;;   # the shared egress network is not per-task
  esac
  state=$(terminal_state "$tid")
  if is_terminal "$state"; then
    echo "  network   $name (task $tid is $state)"
    [ "$APPLY" = 1 ] && { docker network rm "$net" >/dev/null 2>&1 && reaped=$((reaped+1)); }
  else
    echo "  keep      network $name (state '${state:-unknown}')"
  fi
done

if [ "$APPLY" = 1 ]; then
  echo "Reaped $reaped object(s)."
else
  echo "Dry run only; nothing removed."
fi

# Report pool pressure either way: this is the metric that predicts the failure.
printf 'networks in use: %s\n' "$(docker network ls -q | wc -l)"
