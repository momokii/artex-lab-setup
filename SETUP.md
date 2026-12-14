# SETUP — from an empty machine to parity

Every step lists the command and **what you should see**. If the output differs,
stop and read `TROUBLESHOOTING.md`; do not adjust expectations.

Two profiles exist. Choose one **before** starting:

| Profile | UI reachable from | Use when |
|---|---|---|
| `loopback` (default) | the machine itself only | safest; you work on the host |
| `tailnet` (opt-in) | devices on your Tailscale network | you need the UI from another device |

The Tailnet profile is an explicit deviation from the reference invariant
("UI only on 127.0.0.1"); it binds to the `tailscale0` address, never `0.0.0.0`.

## 0. Prerequisites

```bash
docker version --format '{{.Server.Version}}'     # >= 29 recommended
docker compose version --short                    # MUST be >= 2.24.4 (the tailnet overlay needs !override)
git --version; python3 --version                  # python >= 3.10 (stdlib only)
systemctl --user show-environment >/dev/null      # user systemd must work (for the backup timer)
uname -m                                          # amd64 expected; see the arm64 note in TROUBLESHOOTING
```

Disk: **≥ 15 GB free** — the panel image alone is ~6 GB, the lab target ~1 GB,
and the build cache grows during the first build; task data adds 20–34 MB per run.
RAM: ≥ 8 GB (the panel is capped at 4 GB; workers run separately).

## 1. Get this repository

```bash
git clone https://github.com/momokii/artex-lab-setup.git && cd artex-lab-setup
```

If you received it as a folder, `cd` into it; nothing depends on the clone URL.

## 2. Bootstrap

```bash
./scripts/bootstrap.sh
```

Expected output (values differ, shape does not):

```
Created artex/.env from .env.example.
env invariants: ARTEX_BIND_ADDR=127.0.0.1, ARTEX_SANDBOX=required|off, ARTEX_NOISE_PROFILE=quiet, ...
env generated : POSTGRES_PASSWORD, ARTEX_RUNNER_TOKEN (values not printed)
ARTEX source pinned at v0.7.1 (6479ed70f339057118e32b93df238850eed658b7)
Next: put OPENAI_API_KEY or ANTHROPIC_API_KEY in artex/.env, then ./scripts/up.sh
```

It is idempotent: re-running never overwrites an existing secret.

## 3. Provide the model key (human step)

Edit `artex/.env` and set **one** of `OPENAI_API_KEY` or `ANTHROPIC_API_KEY`.
Never paste a key into chat, an issue, or a commit.

Optional, provider-specific:

```
ARTEX_LLM_PROVIDER=openai
ARTEX_LLM_MODEL=deepseek-v4.1-flash
ARTEX_LLM_BASE_URL=https://opencode.ai/inference/go/openai/v1
ARTEX_LLM_RATE_PER_SECOND=3
ARTEX_LLM_RATE_PER_MINUTE=120
```

For the **Tailnet** profile also set:

```
ARTEX_TAILNET_IP=<address shown by: ip -4 -o addr show tailscale0 | awk '{print $4}' | cut -d/ -f1>
ARTEX_TAILNET_PORT=8790        # 8787 may already be taken on that address
```

## 4. Start

```bash
./scripts/up.sh                      # loopback
ARTEX_TAILNET=1 ./scripts/up.sh      # tailnet profile
```

First run builds the images (Go, Node, Chromium); expect tens of minutes.
Expected tail:

```
UI: http://127.0.0.1:8787
```
and `docker ps` showing `artex-artex-1`, `artex-postgres-1`, `artex-artex-runner-1`,
all `(healthy)` once warmed up.

## 5. Admin password + LLM profile

```bash
./scripts/api-setup.sh                 # add ARTEX_TAILNET=1 for the tailnet profile
```

Expected:

```
api: up (http 200) after Ns
setup token: found (not printed)        # only on a brand-new database
password init: http 200                 # only on a brand-new database
login: http 200
llm profile create: http 200
llm profile activate: http 200
llm test (stored profile): http 200
  ok: True | model: ... | latency_ms: ...
jwt saved to .../.lab-jwt (600); admin password at .../.lab-admin-password (600)
```

The session is a **7-day** JWT (`server/auth.go:31`); refresh it with the same
command when the API starts returning 401.

## 6. Seed the rest of the configuration

```bash
./scripts/seed-config.sh               # ARTEX_TAILNET=1 for the tailnet profile
```

Expected — five checks, no failures:

```
PASS  agents.run_seconds         1200
PASS  settings workers/pool      3/True/True
PASS  llm rate limit             3/s, 120/min
PASS  skill bindings             4 rows for: api-recon api-security
PASS  backup timer               active
seed-config: OK
```

If the backup timer is inactive:

```bash
./scripts/install-backup-timer.sh
```

## 6b. Backup timer and first snapshot

Both gates check these: `seed-config.sh` fails when the timer is inactive, and
`readiness.sh` fails when no complete snapshot exists.

```bash
./scripts/install-backup-timer.sh      # daily 03:30, --keep 3 --prune (needs user lingering)
./scripts/backup.sh                    # first snapshot; it verifies itself
./scripts/backup.sh --verify-only      # optional: re-verify every snapshot
```

Expected tail: `Backup ok: .../backups/<stamp>` and `ok <stamp> (checksums + archives + pg_restore -l)`.

If `systemctl --user` reports no session bus, run the commands from a normal login
shell and enable lingering for the user (`loginctl enable-linger "$USER"`).

## 7. Verify — all four must pass before you use it

```bash
ARTEX_TAILNET=1 ./scripts/verify.sh      # omit the flag for loopback
ARTEX_TAILNET=1 ./scripts/readiness.sh
ARTEX_TAILNET=1 ./scripts/selftest.sh
./verify/doctor.sh
```

Expected:

```
verify: default ui=127.0.0.1:8787 wildcard-bind=no proxy=loopback
verify: juice-shop-ports=none
verify: tailnet-profile ui=<ip>:<port> loopback-8788=yes wildcard-bind=no stale-8787=no
verify: source=6479ed7 env=600 sandbox=required compose=valid
...
0 hard failure(s), 3 warning(s)
readiness: OK
...
10 ok, 0 failed
...
doctor: parity OK (N checks)
```

Three `WARN` lines in `readiness.sh` are expected and explained in
`CONFIGURATION.md` (`egress-guard` off, single-profile pool, no notify channel).

## 8. Optional: the lab target

```bash
./scripts/target.sh        # OWASP Juice Shop, internal-only, no host port
./scripts/status.sh
```

## 9. First run

See `RUNBOOK.md`. Minimum viable:

```bash
ARTEX_TAILNET=1 ./scripts/artex-run.sh --target http://juice-shop:3000 \
  --name "first run" --goal-file scripts/goals/all-rounder.md --timeout 7200
./scripts/audit-egress.sh --task <id>
```

## Parity checklist (what "same as the reference" means)

| Area | Expected |
|---|---|
| Source | `git -C artex rev-parse HEAD` = `6479ed70f339057118e32b93df238850eed658b7`, tag `v0.7.1`, tree clean |
| Files | `.env` mode 600, `keys/` 700, `.lab-jwt` and `.lab-admin-password` 600 |
| Ports | UI on loopback or the tailnet address; 8788 loopback only; target has no host port |
| Runtime | `ARTEX_SANDBOX=off` (degraded, unrestricted egress) or `required` (per-task sandbox), `ARTEX_NOISE_PROFILE=quiet`, `ARTEX_DNS_RESOLVERS=off` |
| Budget | task 30M, intent 250k, turns 16 |
| Scale | `workers=3`, `agents.run_seconds=1200`, profile 3 req/s / 120 per min |
| Model | provider/model/base URL as configured; `session_header_key=x-opencode-session` for OpenCode |
| Skills | `api-recon` + `api-security` on `worker` and `pentest` |
| Operations | backup timer active, `--keep 3 --prune`, newest snapshot complete |
| Secrets | `.env` 600, `keys/` 700, `.lab-jwt` and `.lab-admin-password` 600 when present |
| Provider | the key matching `ARTEX_LLM_PROVIDER` is present (anthropic / openai / keyless ollama) |

`verify/doctor.sh` checks every row above — 47 checks in total — and exits non-zero
on any mismatch with the command that fixes it.
