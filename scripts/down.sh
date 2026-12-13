#!/usr/bin/env bash
set -euo pipefail
# shellcheck source=lib/compose.sh
. "$(dirname "${BASH_SOURCE[0]}")/lib/compose.sh"
enter_lab

# --profile target so the lab target stops with the stack; without it the
# juice-shop container is left running after `down`. Compose may fail to remove
# egress-net while the target is still attached, so the cleanup below runs
# regardless of its exit status.
dc --profile target down || true

# Reap per-task containers and networks the runner spawns outside compose. A
# task that ends in settle/timeout can leave its worker and egress proxy behind;
# they are ephemeral and hold no state (task data lives in ./data/tasks).
#
# Ownership is proven by the runner's own labels, never by name. A name-based
# selector (`egress-net`, `artex-task-*`) is daemon-wide and would delete
# another compose project's network that happens to share the name; the runner
# stamps every container and network it creates with artex.task /
# artex.managed_by=artex-runner, which is exactly the set we own.
reaped=0
for id in $(docker ps -aq --filter label=artex.task 2>/dev/null); do
  docker rm -f "$id" >/dev/null 2>&1 && reaped=$((reaped+1))
done
for net in $(docker network ls --filter label=artex.managed_by=artex-runner -q 2>/dev/null); do
  docker network rm "$net" >/dev/null 2>&1 && reaped=$((reaped+1))
done
[ "$reaped" -gt 0 ] && echo "Reaped $reaped leftover per-task container/network object(s)."

# Name collision check: a network called egress-net that survived the reap is
# not ours (it carries no runner label), so it is reported, never deleted.
EGRESS_NET=$(env_value ARTEX_EGRESS_NET 2>/dev/null || true)
EGRESS_NET=${EGRESS_NET:-egress-net}
if docker network ls --format '{{.Name}}' | grep -qx "$EGRESS_NET"; then
  echo "Note: network '$EGRESS_NET' still exists and carries no runner label; left untouched."
fi

echo "Containers stopped. data/, keys/, and pgdata volume are preserved."

# Report the actual result instead of trusting `down || true`: a stopped stack
# must leave no lab container behind.
if ! docker info >/dev/null 2>&1; then
  echo "FAIL: docker daemon is not reachable; cannot verify the stack stopped." >&2
  exit 1
fi
left=$(docker ps -aq --filter label=com.docker.compose.project=artex 2>/dev/null | wc -l)
if [ "$left" -gt 0 ]; then
  echo "WARN: $left lab container(s) still present; run 'docker compose ps' to inspect." >&2
  exit 1
fi
echo "Verified: no lab containers left."
