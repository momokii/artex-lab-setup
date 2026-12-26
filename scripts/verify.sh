#!/usr/bin/env bash
set -euo pipefail
# shellcheck source=lib/compose.sh
. "$(dirname "${BASH_SOURCE[0]}")/lib/compose.sh"
enter_lab

fail() { printf 'FAIL: %s\n' "$*" >&2; exit 1; }
CHECK="$LAB/scripts/lib/verify-config.py"

# --- source pin, secrets, sandbox -------------------------------------------
test "$(git rev-parse HEAD)" = "1418228fc374b9df6bcb2fa1dded695571bf7ceb" \
  || fail "source is not pinned to 1418228fc374b9df6bcb2fa1dded695571bf7ceb"
# A dirty tree means the running code is not the pinned code. HEAD alone cannot
# tell, and the previous version of this script only compared HEAD.
dirty=$(git status --porcelain | wc -l)
[ "$dirty" -eq 0 ] || fail "pinned source has $dirty modified/untracked file(s); the running build is not the pinned tree"
test "$(stat -c '%a' .env)" = "600" || fail ".env is not mode 600"
for f in "$LAB/.lab-jwt" "$LAB/.lab-admin-password"; do
  [ -e "$f" ] || continue
  test "$(stat -c '%a' "$f")" = "600" || fail "$(basename "$f") is not mode 600"
done
grep -q '^ARTEX_BIND_ADDR=127.0.0.1$' .env || fail "ARTEX_BIND_ADDR is not 127.0.0.1"
# required = per-task sandbox + egress proxy; off = degraded, tools run in the
# panel with unrestricted network. Both are explicit choices; anything else is a
# mistake.
SANDBOX_MODE=$(grep -E '^ARTEX_SANDBOX=' .env | tail -1 | cut -d= -f2)
case "$SANDBOX_MODE" in
  required) : ;;
  off) printf 'note: ARTEX_SANDBOX=off — no per-task sandbox and no egress proxy\n' >&2 ;;
  *) fail "ARTEX_SANDBOX is '${SANDBOX_MODE:-unset}'; want required or off" ;;
esac

# State directories the compose file bind-mounts. Missing ones are created by
# Docker as root:root, which is why they are checked rather than assumed.
for d in data keys; do
  [ -d "$d" ] || fail "$d/ is missing (mkdir -p data keys)"
done
[ "$(stat -c '%a' keys)" = "700" ] || fail "keys/ is not mode 700"

# --- default profile --------------------------------------------------------
# Resolved WITHOUT the overlay even when ARTEX_TAILNET=1 is set for the profile
# below, so the check proves the default path stayed loopback.
DEFAULT_FILES=(-f docker-compose.yml -f ../docker-compose.lab.yml)
docker compose "${DEFAULT_FILES[@]}" --profile target config --format json 2>/dev/null \
  | python3 "$CHECK" - default \
  || fail "default profile failed the port invariants"

# --- opt-in Tailnet profile -------------------------------------------------
if tailnet_enabled; then
  TIP=$(require_env ARTEX_TAILNET_IP)
  TPORT=$(require_env ARTEX_TAILNET_PORT)
  [ "$TPORT" != "$UI_PORT" ] || fail "host port $TPORT collides with the container port; pick another"

  TAIL_FILES=(-f docker-compose.yml -f ../docker-compose.lab.yml -f ../docker-compose.tailnet.yml)
  TIP="$TIP" TPORT="$TPORT" docker compose "${TAIL_FILES[@]}" --profile target config --format json 2>/dev/null \
    | TIP="$TIP" TPORT="$TPORT" python3 "$CHECK" - tailnet \
    || fail "tailnet profile failed the port invariants"
fi

# --- running state (only when the stack is up) ------------------------------
# The checks above prove intent; this one proves what the daemon is actually
# publishing. Skipped when the container is not running.
if cid=$(dc ps -q artex 2>/dev/null) && [ -n "$cid" ]; then
  RUNTIME=$(docker inspect "$cid" --format '{{range $p, $b := .NetworkSettings.Ports}}{{range $b}}{{.HostIp}}:{{.HostPort}}->{{$p}} {{end}}{{end}}')
  printf '%s' "$RUNTIME" | grep -q '0\.0\.0\.0:' && fail "running container publishes on 0.0.0.0: $RUNTIME"
  if tailnet_enabled; then
    TIP=$(require_env ARTEX_TAILNET_IP)
    TPORT=$(require_env ARTEX_TAILNET_PORT)
    printf '%s' "$RUNTIME" | grep -q "$TIP:$TPORT->$UI_PORT/tcp" \
      || fail "running container does not publish $TIP:$TPORT->$UI_PORT: $RUNTIME"
    printf '%s' "$RUNTIME" | grep -q "127.0.0.1:8787->$UI_PORT" \
      && fail "running container still publishes the loopback UI port: $RUNTIME"
    echo "verify: runtime ui=$TIP:$TPORT wildcard-bind=no"
  else
    if printf '%s' "$RUNTIME" | grep -q "127.0.0.1:$UI_PORT->$UI_PORT"; then
      echo "verify: runtime ui=127.0.0.1:$UI_PORT wildcard-bind=no"
    elif printf '%s' "$RUNTIME" | grep -qE '100\.(6[4-9]|[7-9][0-9]|1[01][0-9]|12[0-7])\.[0-9]+\.[0-9]+:' ; then
      # The stack is up with the tailnet overlay but this run did not ask for
      # it. Say so instead of reporting a bare port mismatch.
      fail "the running stack publishes on a tailnet address ($RUNTIME); re-run with ARTEX_TAILNET=1"
    else
      fail "running container does not publish 127.0.0.1:$UI_PORT: $RUNTIME"
    fi
  fi
fi

echo "verify: source=$(git rev-parse --short HEAD) env=600 sandbox=${SANDBOX_MODE:-?} compose=valid"
