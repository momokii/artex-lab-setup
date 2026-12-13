#!/usr/bin/env bash
set -euo pipefail
# shellcheck source=lib/compose.sh
. "$(dirname "${BASH_SOURCE[0]}")/lib/compose.sh"

TAG="v0.7.1"
COMMIT="6479ed70f339057118e32b93df238850eed658b7"

cd "$LAB" || die "FAIL: $LAB not found"
if [ ! -d artex/.git ]; then
  git clone --branch "$TAG" --depth 1 https://github.com/BaaRai/ARTEX.git artex
fi
cd "$ARTEX_DIR" || die "FAIL: $ARTEX_DIR not found"

actual="$(git rev-parse HEAD)"
if [ "$actual" != "$COMMIT" ]; then
  echo "ERROR: ARTEX source is $actual, expected $COMMIT" >&2
  exit 1
fi

# .env.example ships the safe values commented out (# ARTEX_SANDBOX=required,
# # ARTEX_NOISE_PROFILE=balanced), so a straight copy makes verify.sh fail on a
# clean clone. The invariants are written explicitly instead of being left to
# the operator to notice.
if [ ! -f .env ]; then
  cp .env.example .env
  echo "Created artex/.env from .env.example."
fi
chmod 600 .env

# Enforces the lab invariants, fills the budgets, and generates
# POSTGRES_PASSWORD + ARTEX_RUNNER_TOKEN when they are empty: without the runner
# token docker-compose.yml refuses to start (`:?`), which is how a fresh machine
# failed before the first task.
python3 "$LAB/scripts/lib/env-invariants.py" "$ARTEX_DIR/.env"

# The compose file bind-mounts these; created by Docker as root:root otherwise.
mkdir -p data keys
chmod 700 keys

echo "ARTEX source pinned at $TAG ($COMMIT)"
echo "Next: put OPENAI_API_KEY or ANTHROPIC_API_KEY in artex/.env, then ./scripts/up.sh"
