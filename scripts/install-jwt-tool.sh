#!/usr/bin/env bash
# Optional: install jwt_tool (upstream ticarpi/jwt_tool, GPL-3.0) into the panel's
# data volume so it survives container recreates. It is not vendored in this
# repo: this script fetches it at install time together with its pip deps.
#
# Usage:
#   ./scripts/install-jwt-tool.sh
#   docker exec artex-artex-1 sh -c \
#     'PYTHONPATH=/app/data/tools/jwt_tool/pylibs python3 /app/data/tools/jwt_tool/jwt_tool.py -h'
set -euo pipefail
# shellcheck source=lib/compose.sh
. "$(dirname "${BASH_SOURCE[0]}")/lib/compose.sh"
enter_lab

# Pinned upstream commit; override for a newer one with JWT_TOOL_REF=<sha|tag>.
REF="${JWT_TOOL_REF:-3bc7407cf2222d6a821dcc19c776e5a1b1cb9a9b}"
BASE="https://raw.githubusercontent.com/ticarpi/jwt_tool/${REF}"
DIR=/app/data/tools/jwt_tool

dc exec -T artex sh -c "mkdir -p $DIR"
dc exec -T artex sh -c "curl -fsSL -o $DIR/jwt_tool.py $BASE/jwt_tool.py"
dc exec -T artex sh -c "curl -fsSL -o $DIR/requirements.txt $BASE/requirements.txt"
dc exec -T artex sh -c "pip3 install --quiet --disable-pip-version-check --target $DIR/pylibs -r $DIR/requirements.txt >/dev/null"
dc exec -T artex sh -c "PYTHONPATH=$DIR/pylibs python3 $DIR/jwt_tool.py -h >/dev/null 2>&1" \
  || die "FAIL: jwt_tool installed but did not run (-h failed)"
echo "jwt_tool installed: $DIR/jwt_tool.py (PYTHONPATH=$DIR/pylibs)"
