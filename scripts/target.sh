#!/usr/bin/env bash
set -euo pipefail
# shellcheck source=lib/compose.sh
. "$(dirname "${BASH_SOURCE[0]}")/lib/compose.sh"
enter_lab
dc --profile target up -d juice-shop
echo "Target is internal-only: http://juice-shop:3000 (no host port)."
