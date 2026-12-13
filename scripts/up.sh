#!/usr/bin/env bash
set -euo pipefail
# shellcheck source=lib/compose.sh
. "$(dirname "${BASH_SOURCE[0]}")/lib/compose.sh"
enter_lab

if ! grep -Eq '^(ANTHROPIC_API_KEY|OPENAI_API_KEY)=.+' .env; then
  echo "No LLM key configured in artex/.env; add one before the first task." >&2
  echo "Starting the stack anyway (UI will work; tasks need a model)." >&2
fi

# ARTEX_TAILNET=1 adds the opt-in overlay that publishes the UI on the Tailnet
# address instead of loopback. juice-shop and 8788 stay loopback/internal.
# Resolved before the build so a missing ARTEX_TAILNET_IP fails in a second,
# not after a ten-minute image build.
UI=$(ui_url)

# Bind mounts the compose file expects; Docker creates missing ones as root:root.
mkdir -p data keys
chmod 700 keys

# The worker and the per-task egress proxy live behind the build-only profile, so
# `up` alone never builds them and the first task fails with "No such image".
for img in artex-worker:local artex-egress-proxy:local; do
  if ! docker image inspect "$img" >/dev/null 2>&1; then
    echo "Building $img (needed by the sandbox runner; first run only)..."
    case "$img" in
      artex-worker:*) svc=artex-worker ;;
      *) svc=artex-egress-proxy ;;
    esac
    dc --profile build-only build "$svc"
  fi
done

dc up -d --build
echo "UI: $UI"
echo "Setup token:"
dc logs artex 2>/dev/null | grep -m1 'Setup token' || true
