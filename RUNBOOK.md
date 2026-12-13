# RUNBOOK — operating the lab

## What "success" means

A session succeeded when **all three** hold:

1. `readiness.sh` exits 0 (and `doctor.sh` reports parity).
2. The task produced a report with at least one proven finding — `timeout` is a
   normal terminal state, `done` is not required.
3. The task's egress audit lists only the intended host.

A run that ends `timeout` with findings is a success. A run that ends `done` with
nothing proven is not.

## Daily operations

```bash
# 1. Is anything wrong before I start?
ARTEX_TAILNET=1 ./scripts/readiness.sh

# 2. Refresh the API session if the last one is older than ~6 days
#    (the JWT lives 7 days; 401 everywhere is the symptom)
ARTEX_TAILNET=1 ./scripts/api-setup.sh

# 3. Run one assessment
ARTEX_TAILNET=1 ./scripts/artex-run.sh \
  --target https://<your-host> --allow-host <your-host> \
  --goal-file scripts/goals/all-rounder.md \
  --name "<host> — all-rounder" --timeout 7200

# 4. Prove the scope after the run
./scripts/audit-egress.sh --task <id>          # hosts, allow/deny, errors
./scripts/audit-egress.sh --fail-on-deny       # CI-style gate

# 5. Keep the result outside ARTEX
./scripts/export-brain.sh --all --apply        # if ~/brain exists
cp reports/task-<id>-*.zip ~/somewhere/        # otherwise

# 6. Reclaim disk once the result is durable
./scripts/archive-and-prune.sh --keep 3        # preview
./scripts/archive-and-prune.sh --keep 3 --apply
```

## Running a suite (one task per class)

When a single all-rounder is too long, split it — each class becomes its own task
with a finite goal, so every one reaches `done` instead of settling at a deadline:

```bash
ARTEX_TAILNET=1 ./scripts/artex-suite.sh \
  --target https://<host> --allow-host <host> --suite web-api --timeout 2400
```

Suites available: `web-api` (input-validation, injection, access-control,
disclosure) and `next-app` (input-validation, auth-session, injection, disclosure).
The script prints a summary table with status and findings per class.

## Choosing a goal

| Goal file | Coverage | Shape | Use when |
|---|---|---|---|
| `all-rounder.md` | 10 areas | ~1–2 h, one report, reaches `done` with the reference settings | full assessment of one host |
| `comprehensive.md` | 7 areas | ~30–50 min | faster pass, broad but less protocol detail |
| `fact-closured.md` | 4 areas | ~25–40 min | you specifically want `done` quickly |
| `per-class/*.md` | 1 class each | 10–35 min | targeted retest or incremental work |

Preview a goal without touching the target:

```bash
ARTEX_TAILNET=1 ./scripts/artex-run.sh --target https://x.test \
  --goal-file scripts/goals/all-rounder.md --render-only
```

## Why a task ends `timeout`

Two independent reasons, both visible in `docker logs artex-artex-1`:

- **Deadline**: `timeleft_seconds` reached. Expected for long runs.
- **Budget**: `run budget exhausted`. The reserve is `max(5%, 20k)`; if the
  settling drain (`workers × intent budget`) exceeds it, the final planner round is
  skipped and goals stay open. Keep `workers × intent < 5% × task budget`.

`readiness.sh` fails `dispatch math` when that inequality breaks.

## Backup and restore

```bash
./scripts/backup.sh                    # snapshot + verify (checksums, archives, pg_restore -l)
./scripts/backup.sh --verify-only      # verify every snapshot
systemctl --user list-timers artex-backup.timer
```

A snapshot holds `postgres.dump`, `keys.tar.gz`, `data.tar.gz`, `env.backup`,
`SHA256SUMS`. Restore procedure (destructive — get human approval first):

```bash
set -a; . ./artex/.env; set +a                 # POSTGRES_USER / POSTGRES_DB for the commands below
SNAP=backups/<snapshot>                        # e.g. backups/20261213-033551Z
./scripts/backup.sh --verify-only              # prove the snapshot is intact before you use it
./scripts/down.sh

# 1. database: start only postgres, restore into it
docker compose -f artex/docker-compose.yml -f docker-compose.lab.yml -p artex up -d postgres
docker compose -f artex/docker-compose.yml -f docker-compose.lab.yml -p artex exec -T postgres \
  sh -c 'cat > /tmp/r.dump && pg_restore -U "$POSTGRES_USER" -d "$POSTGRES_DB" --clean --if-exists --no-owner /tmp/r.dump' \
  < "$SNAP/postgres.dump"

# 2. keys and data: extract as the container's own user, then start the stack
docker run --rm -i -v "$PWD/artex/keys:/dest" -v "$PWD/$SNAP:/src:ro" debian:bookworm-slim \
  sh -c 'tar -C / -xzf /src/keys.tar.gz --strip-components=1 -C /dest'
docker run --rm -i -v "$PWD/artex/data:/dest" -v "$PWD/$SNAP:/src:ro" debian:bookworm-slim \
  sh -c 'tar -C / -xzf /src/data.tar.gz --strip-components=1 -C /dest'

./scripts/up.sh
ARTEX_TAILNET=1 ./scripts/verify.sh && ARTEX_TAILNET=1 ./scripts/readiness.sh
```

On the Tailnet profile add `-f docker-compose.tailnet.yml` to every compose call,
or export `ARTEX_TAILNET_IP` first: the overlay refuses to resolve without it.

`env.backup` matters: restore the database without the matching `.env` and the
encrypted secrets cannot be opened.

## Reclaiming disk

Task data grows 20–34 MB per long run. `archive-and-prune.sh` refuses to delete a
task unless: it is terminal, a vault note with `source_id: artex-task-<id>` exists,
a report zip exists (or the task had no findings), and it is not among the newest
`--keep N`. Findings are never deleted (no FK cascade).

## Refreshing the ARTEX source (upgrade)

The pin is deliberate. To move it:

1. Choose a tag, verify its release artefacts (`PROVENANCE.md`).
2. Update the commit in `scripts/bootstrap.sh` **and** `scripts/verify.sh`, and
   `artex.commit`/`artex.tag` in `verify/parity.json`.
3. `rm -rf artex && ./scripts/bootstrap.sh`
4. `./scripts/up.sh` (rebuild), then `./scripts/verify.sh`, `./scripts/readiness.sh`,
   `./scripts/selftest.sh`, `./verify/doctor.sh`.
5. Migrations run forward only (`docs/OPS.md:67-70`) — back up before upgrading.

## Task control

```bash
# pause / resume (a paused task keeps its containers)
curl -K auth.conf -X POST "$UI/api/tasks/<id>/control" -H 'Content-Type: application/json' -d '{"action":"pause"}'
# stop waiting without deleting: the runner settles at the deadline
```

Deleting a task is `DELETE /api/tasks/<id>` — irreversible for the task row and its
`data/tasks/<id>`; findings survive.
