#!/usr/bin/env bash
# Install (or remove) the user-level systemd timer that runs scripts/backup.sh
# daily. User-level on purpose: no sudo, no system-wide unit, and it lives in
# ~/.config/systemd/user so removing it is one command.
#
# Requires user lingering for the timer to fire while you are logged out; with
# Linger=yes (this machine) it does.
#
# Usage:
#   ./scripts/install-backup-timer.sh            # install + enable + start
#   ./scripts/install-backup-timer.sh --remove   # disable + delete units
#   ./scripts/install-backup-timer.sh --status
set -euo pipefail
# shellcheck source=lib/compose.sh
. "$(dirname "${BASH_SOURCE[0]}")/lib/compose.sh"

UNIT_DIR="${XDG_CONFIG_HOME:-$HOME/.config}/systemd/user"
SRC="$LAB/scripts/systemd"

need_systemd() {
  command -v systemctl >/dev/null 2>&1 || die "FAIL: systemctl not found"
  systemctl --user show-environment >/dev/null 2>&1 \
    || die "FAIL: no user systemd session bus; run this from a normal login session"
}

case "${1:-install}" in
  --remove|remove)
    need_systemd
    systemctl --user disable --now artex-backup.timer 2>/dev/null || true
    rm -f "$UNIT_DIR/artex-backup.timer" "$UNIT_DIR/artex-backup.service"
    systemctl --user daemon-reload 2>/dev/null || true
    echo "Removed artex-backup.timer and artex-backup.service from $UNIT_DIR"
    exit 0
    ;;
  --status|status)
    need_systemd
    systemctl --user list-timers artex-backup.timer --no-pager 2>/dev/null || true
    systemctl --user status artex-backup.timer --no-pager 2>/dev/null | head -5 || true
    exit 0
    ;;
  install) ;;
  *) die "unknown argument: $1 (install|--remove|--status)" ;;
esac

need_systemd
mkdir -p "$UNIT_DIR"

# Absolute lab path is baked in at install time: systemd does not expand $LAB and
# a unit that depends on the caller's shell would be ambiguous.
for unit in artex-backup.service artex-backup.timer; do
  sed "s|@LAB@|$LAB|g" "$SRC/$unit" > "$UNIT_DIR/$unit"
  chmod 600 "$UNIT_DIR/$unit"
  echo "installed $UNIT_DIR/$unit"
done

systemctl --user daemon-reload
systemctl --user enable --now artex-backup.timer
echo
systemctl --user list-timers artex-backup.timer --no-pager || true
echo
echo "Run one backup now to prove the unit works:"
echo "  systemctl --user start artex-backup.service && systemctl --user status artex-backup.service --no-pager | head -5"
echo "Remove later with: $0 --remove"
