# TROUBLESHOOTING — symptom, cause, fix

Each entry is a failure that actually happened while building this lab. Read the
symptom, apply the fix, then re-run the gate that failed.

## The stack will not start

**`docker compose` refuses with `Please set ARTEX_RUNNER_TOKEN in .env`**
The runner token gates startup (`docker-compose.yml:85`) and `.env.example` ships
it empty.
→ `./scripts/bootstrap.sh` (it generates the token), or set
`ARTEX_RUNNER_TOKEN=$(openssl rand -base64 32)` in `artex/.env`. Same for
`POSTGRES_PASSWORD`.

**`all predefined address pools have been fully subnetted`**
Docker ran out of bridge subnets: every task creates a network and the runner does
not remove them when a task settles.
→ `./scripts/reap.sh --apply` (removes only objects whose task is terminal or
gone). `artex-run.sh` now reaps automatically before each run.

**`network artex-task-N has active endpoints`**
The network is still attached to a container.
→ `./scripts/reap.sh --apply` again, or `docker rm -f artex-worker-N artex-egress-N`.

**`!override` ignored / ports accumulate**
Compose older than 2.24.4 appends the overlay's `ports` instead of replacing them.
→ upgrade Docker Compose (≥ 2.24.4). `verify/doctor.sh` checks the version.

## Authentication

**Every API call returns 401**
The session JWT expires after 7 days (`server/auth.go:31`). `readiness.sh` degrades
its API-dependent checks to `WARN`.
→ `ARTEX_TAILNET=1 ./scripts/api-setup.sh` (re-login with the stored password,
rewrites `.lab-jwt`).

**`setup token` not found**
The token is printed once, on a database with no password.
→ `docker compose ... logs artex | grep 'Setup token'`, or run `api-setup.sh` which
reads it from the log.

**A script dies with `'str' object has no attribute 'get'`**
It parsed an error body as JSON because the session was invalid.
→ refresh the session; `selftest.sh` now checks it up front and says so.

## Model calls

**`status 429` in the log**
Too many concurrent requests to the provider. Six workers with no client-side rate
limit produced eight 429s in one session.
→ keep `rate_per_second=3` on the profile (`seed-config.sh`) and `workers=3`.

**`MissingSessionID` / 400 from OpenCode**
The OpenAI-compatible OpenCode endpoint requires a session header.
→ the profile must carry `session_header_key=x-opencode-session` (`api-setup.sh`
sets it when the base URL contains `opencode.ai`).

**`weird: profile created but readiness says llm limit FAIL`**
A new profile starts with `rate_per_second=0`.
→ `./scripts/seed-config.sh`.

## Tasks

**A task ends `timeout` with `goals 0 met`**
`workers × intent budget` exceeded the wrap-up reserve, so the settling drain
skipped the final planner round — the only round that closes goals from facts. Also
check `agents.run_seconds`: if it equals the task timeout, workers never yield.
→ `workers=3`, `intent=450k`, `run_seconds=1200`, task budget 30M, timeout 7200;
`readiness.sh` fails `dispatch math` if this is wrong.

**A task pauses with `sandbox runner unavailable`**
Either the runner is unhealthy, or it could not create the network (see subnet
exhaustion).
→ `docker ps` for `artex-artex-runner-1`, then `./scripts/reap.sh --apply`.

**Zero findings after a run**
Almost always scope, not the model. Check the audit first:
`./scripts/audit-egress.sh --task <id>` — a row of `deny` means the scope was not
approved.
→ approve the target in Task Scope, or run with `artex-run.sh`, which approves the
allowlisted host itself.

**`egress denied: IP 127.0.0.1 is not in task scope CIDRs`**
`WebFetch` goes through a proxy on loopback and the sandbox policy denies loopback.
This is a known limitation of this deployment.
→ use bash `curl` for evidence; do not rely on `WebFetch`.

**Retester fails with `missing task sandbox context`**
A retest is a conversation without a `TaskID`, and `ExecInSandbox` refuses that
(`agent/sandbox.go:94-96`).
→ expected; re-verify findings manually.

**`finding_traffic_bindings` stays 0**
Worker traffic goes through the per-task egress proxy, not the panel's recording
proxy, so no exchanges are stored for binding.
→ expected; findings are still valid and exported.

## Data and disk

**`prune.sh` deletes nothing, or seems to do nothing for traffic**
By design. `data/traffic/{_ca,_index,_blobs}` is a single store; an mtime sweep
would destroy the CA and the index. Only `egress-audit/<task>` is pruned.
→ use `archive-and-prune.sh` for task data.

**Old snapshot fails with `missing env.backup`**
Snapshots created before `.env` was included cannot be restored.
→ delete them; keep the ones that pass `./scripts/backup.sh --verify-only`.

**Backups keep growing**
The timer used to run `backup.sh` without `--prune`, so retention never happened.
→ the unit must pass `--keep 3 --prune`; `./scripts/install-backup-timer.sh` and
`doctor.sh` check it.

## Second brain

**A note stays uncommitted in the vault**
The vault watcher commits only `10 Projects/`, `40 Archive/`, `Home.md`,
`90 Meta/` — not `20 Areas/`.
→ always write through `brain put --commit`; `export-brain.sh` does.

**`make check` complains about a broken link**
`brain put` rolls back a body that links to a note which does not exist.
→ write the report path as inline code, not as a wikilink.

## Platform

**The pinned target image will not pull on arm64**
`docker-compose.lab.yml` pins the **linux/amd64** manifest digest of Juice Shop.
→ on arm64, remove the `@sha256:` pin (accepting a mutable tag) or use an amd64 host.
The ARTEX images themselves build natively.
