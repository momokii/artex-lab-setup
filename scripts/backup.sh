#!/usr/bin/env bash
# Backup the lab state that a rebuild cannot recreate: the PostgreSQL volume,
# the JWT/secret keys, the task data, AND artex/.env.
#
# .env matters: a dump restored against a database encrypted with secret.key is
# useless without POSTGRES_PASSWORD/ARTEX_RUNNER_TOKEN/the encryption key from
# .env. A backup that cannot be restored is not a backup.
#
# Usage:
#   ./scripts/backup.sh                  # write a snapshot (verifies it)
#   ./scripts/backup.sh --keep 5         # keep the newest 5 (default 7, min 1)
#   ./scripts/backup.sh --prune          # also delete snapshots beyond --keep
#   ./scripts/backup.sh --verify-only    # integrity-check existing snapshots
set -euo pipefail
# shellcheck source=lib/compose.sh
. "$(dirname "${BASH_SOURCE[0]}")/lib/compose.sh"
enter_lab

umask 077
BACKUP_ROOT="$LAB/backups"
KEEP=7
VERIFY_ONLY=0
PRUNE=0
while [ $# -gt 0 ]; do
  case "$1" in
    --keep) KEEP="${2:?--keep needs a number}"; shift 2 ;;
    --prune) PRUNE=1; shift ;;
    --verify-only) VERIFY_ONLY=1; shift ;;
    -h|--help) sed -n '2,14p' "$0"; exit 0 ;;
    *) die "unknown argument: $1" ;;
  esac
done
case "$KEEP" in
  ''|*[!0-9]*) die "FAIL: --keep must be a positive integer" ;;
esac
# --keep 0 would prune the snapshot this run just created and still print "ok".
[ "$KEEP" -ge 1 ] || die "FAIL: --keep must be at least 1 (keeping zero snapshots is not a backup)"

mkdir -p "$BACKUP_ROOT"
chmod 700 "$BACKUP_ROOT"

postgres_running() { dc ps -q postgres 2>/dev/null | grep -q .; }

verify_snapshot() {
  local dir="$1" name
  name=$(basename "$dir")
  for f in postgres.dump keys.tar.gz data.tar.gz env.backup; do
    [ -s "$dir/$f" ] || { echo "FAIL: $name is missing or has an empty $f" >&2; return 1; }
  done
  [ -f "$dir/SHA256SUMS" ] || { echo "FAIL: $name has no checksums" >&2; return 1; }
  ( cd "$dir" && sha256sum -c SHA256SUMS >/dev/null ) \
    || { echo "FAIL: $name checksum mismatch" >&2; return 1; }
  # Checksums prove the bytes did not change; they do not prove the tarballs are
  # readable archives, which is what a restore actually needs.
  tar -tzf "$dir/keys.tar.gz" >/dev/null 2>&1 \
    || { echo "FAIL: $name keys.tar.gz is not a readable gzip archive" >&2; return 1; }
  tar -tzf "$dir/data.tar.gz" >/dev/null 2>&1 \
    || { echo "FAIL: $name data.tar.gz is not a readable gzip archive" >&2; return 1; }
  tar -tzf "$dir/keys.tar.gz" | grep -qx 'keys/secret.key' \
    || { echo "FAIL: $name keys.tar.gz does not contain keys/secret.key" >&2; return 1; }

  if postgres_running; then
    # -l only lists the archive table of contents; it does not touch the live DB.
    # pg_restore seeks in the archive, so it needs a real file — /dev/stdin over
    # `exec -T` is a pipe and always fails.
    dc exec -T postgres sh -c \
      'cat > /tmp/verify.dump && { pg_restore -l /tmp/verify.dump > /dev/null; rc=$?; rm -f /tmp/verify.dump; exit $rc; }' \
      < "$dir/postgres.dump" \
      || { echo "FAIL: $name dump is not readable by pg_restore" >&2; return 1; }
    echo "ok $name (checksums + archives + pg_restore -l)"
  else
    # Postgres is down: checksums and archives are still provable, the dump's TOC
    # is not. Say so instead of reporting a false failure.
    echo "ok $name (checksums + archives; pg_restore -l skipped, postgres not running)"
  fi
}

if [ "$VERIFY_ONLY" = "1" ]; then
  found=0
  bad=0
  for d in "$BACKUP_ROOT"/[0-9]*Z; do
    [ -d "$d" ] || continue
    found=$((found+1))
    verify_snapshot "$d" || bad=$((bad+1))
  done
  [ "$found" -gt 0 ] || die "FAIL: no snapshots under $BACKUP_ROOT"
  [ "$bad" -eq 0 ] || die "FAIL: $bad of $found snapshot(s) failed verification"
  exit 0
fi

postgres_running || die "FAIL: postgres is not running; start the stack (./scripts/up.sh) or dump with pg_dump against a stopped instance manually"

stamp=$(date -u +%Y%m%d-%H%M%SZ)
out="$BACKUP_ROOT/$stamp"
mkdir -p "$out"
chmod 700 "$out"

echo "Dumping PostgreSQL..."
dc exec -T postgres pg_dump -U "${POSTGRES_USER:-artex}" \
  -d "${POSTGRES_DB:-artex}" -Fc > "$out/postgres.dump"

echo "Archiving keys/, data/ and .env..."
# keys/ is written by the container as root (jwt.key, secret.key), so the host user
# cannot read it — archive it from inside the container instead of with a host
# `tar`, which fails with "Permission denied" on those two files.
dc exec -T artex tar -C /app -czf - keys > "$out/keys.tar.gz"
# exec-home belongs to the uid-10001 executor and is regenerated on boot. The
# member names inside the archive are "data/exec-home/...", so the exclude must
# match that, not "./data/exec-home" (which matched nothing).
dc exec -T artex tar -C /app -czf - --exclude=data/exec-home data > "$out/data.tar.gz"
# The compose file reads .env at startup; without it a restored dump has no
# database password, runner token or encryption key.
cp .env "$out/env.backup"
chmod 600 "$out/env.backup"

for f in postgres.dump keys.tar.gz data.tar.gz env.backup; do
  [ -s "$out/$f" ] || die "FAIL: $f is empty (backup aborted before it was complete)"
done

( cd "$out" && sha256sum postgres.dump keys.tar.gz data.tar.gz env.backup > SHA256SUMS )
chmod 600 "$out"/*

verify_snapshot "$out" >/dev/null || die "FAIL: snapshot $stamp is not valid; left in place for inspection"
echo "Backup ok: $out"
du -sh "$out"

# Pruning is opt-in: deleting backups automatically is a decision, not a default.
mapfile -t snaps < <(find "$BACKUP_ROOT" -maxdepth 1 -mindepth 1 -type d -name '[0-9]*Z' -printf '%f\n' | sort -r)
if [ "${#snaps[@]}" -gt "$KEEP" ]; then
  extra=("${snaps[@]:$KEEP}")
  if [ "$PRUNE" = "1" ]; then
    for old in "${extra[@]}"; do
      echo "Pruning $old"
      rm -rf "${BACKUP_ROOT:?}/$old"
    done
  else
    echo "Note: ${#extra[@]} snapshot(s) beyond --keep $KEEP not removed (add --prune): ${extra[*]}"
  fi
fi
