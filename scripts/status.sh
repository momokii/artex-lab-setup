#!/usr/bin/env bash
set -euo pipefail
# shellcheck source=lib/compose.sh
. "$(dirname "${BASH_SOURCE[0]}")/lib/compose.sh"
enter_lab

UI=$(ui_url)
dc ps
printf '\nUI %s: ' "$UI"
curl -sS -o /dev/null -w '%{http_code}\n' "$UI/" || true
printf 'Setup token (if still printed): '
dc logs artex 2>/dev/null | grep -m1 'Setup token' || echo 'see logs'
