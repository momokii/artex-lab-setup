# artex-lab-setup

Reproducible, documented, end-to-end lab setup for **ARTEX v0.7.2**
([BaaRai/ARTEX](https://github.com/BaaRai/ARTEX), a community continuation —
not the official project). It turns one Linux host with Docker into an
orchestrated, checkable autonomous pentest lab: pinned source, a written-down
configuration with parity checks, reviewable goal prompts, scope evidence and
durable results.

This repository is **documentation plus the exact scripts**, not the ARTEX
source. `bootstrap.sh` clones ARTEX at the pinned commit; nothing is vendored
here. Everything can be re-verified on the machine where it runs.

```
ARTEX source : https://github.com/BaaRai/ARTEX  tag v0.7.2  commit 1418228fc374b9df6bcb2fa1dded695571bf7ceb
Licence      : AGPL-3.0 (ARTEX) · MIT (this repo's scripts and docs)
Status       : BaaRai is a COMMUNITY CONTINUATION; pin and isolate it
```

## At a glance

| | |
|---|---|
| Stack | `artex` panel + `artex-runner` + `postgres:16-alpine`; optional `juice-shop` lab target behind a compose profile |
| UI | `127.0.0.1:8787` by default; opt-in Tailnet overlay (`docker-compose.tailnet.yml`) on `<tailscale0 ip>:8790` |
| Execution mode | `ARTEX_SANDBOX=required` (per-task worker + egress proxy) or `off` (degraded: tools run in the panel, unrestricted egress). **This lab currently runs `off`** — see [Execution modes](#execution-modes) |
| Budget | task 30M tokens · per-intent 450k tokens / 30 turns · workers 3 · `agents.run_seconds` 1200 · provider 3 req/s, 120/min |
| Model | one OpenAI-compatible LLM profile (`deepseek-v4.1-flash` via OpenCode Go; `reasoning_effort=high`) |
| Goal prompt | `scripts/goals/all-rounder-bugbounty.md` (v6.1, recommended) — 13 OWASP WSTG areas, non-destructive proof standard |
| Proof | `verify.sh`, `readiness.sh`, `selftest.sh`, `verify/doctor.sh` (47 parity checks) — see [End-to-end](#end-to-end-what-green-looks-like) |
| Durability | verified daily backup (`--keep 3`), reports kept outside Git, optional Obsidian export |

## Architecture

```mermaid
flowchart LR
    OP["Operator / browser"] -->|"UI 127.0.0.1:8787 (or Tailnet :8790)"| P["artex panel (ARTEX v0.7.2)"]
    P --> PG[("Postgres 16")]
    P -->|"/api/llm"| LLM["LLM provider<br/>(OpenAI-compatible API)"]
    subgraph MODE["Task execution"]
        direction TB
        RQ["ARTEX_SANDBOX=required<br/>artex-runner → per-task worker + egress proxy"]
        OF["ARTEX_SANDBOX=off (this lab default)<br/>tools run inside the panel container"]
    end
    P --> RQ
    P --> OF
    RQ -->|"task scope only"| T["Target in scope"]
    OF -->|"unrestricted egress"| T
```

Every task is given an approved **scope** (host + CIDR) and the goal text. The
panel splits the goal into goals and intents, dispatches workers, records facts,
files findings, and writes a report. With `ARTEX_SANDBOX=required` the worker
runs in a disposable container and can only reach its task scope through a
per-task egress proxy; with `off` there is no container and no proxy — the
worker's tools run in the panel with the panel's network access.

## End-to-end flow

```mermaid
flowchart TD
    A["1 bootstrap.sh<br/>clone pinned ARTEX + write artex/.env (secrets)"] --> B["2 up.sh<br/>build images, start stack"]
    B --> C["3 api-setup.sh<br/>admin password, LLM profile, API session (JWT 7 d)"]
    C --> D["4 seed-config.sh<br/>workers, run_seconds, pool, rate limit, skill bindings"]
    D --> E["5 verify.sh · readiness.sh · verify/doctor.sh · selftest.sh"]
    E --> F["6 artex-run.sh --goal-file scripts/goals/...<br/>task → report zip · egress audit · cost.sh"]
    F --> G["7 export-brain.sh / backup.sh<br/>results and snapshots live outside this repo"]
```

| Step | Command | What it does | How to prove it worked |
|---|---|---|---|
| 1 | `scripts/bootstrap.sh` | clones ARTEX at the pinned tag/commit and refuses anything else; creates `artex/.env` with generated secrets | `git -C artex rev-parse HEAD` = commit in the header |
| 2 | `scripts/up.sh` | builds the panel image (and runner/worker/proxy images if missing), starts the stack | `docker ps` shows `artex-artex-1 (healthy)`, `artex-postgres-1`, `artex-artex-runner-1` |
| 3 | `scripts/api-setup.sh` | sets the admin password, creates/updates the LLM profile, tests the model, saves a session token in `.lab-jwt` | `llm test (stored profile)` → `ok: True` |
| 4 | `scripts/seed-config.sh` | `workers=3`, `agents.run_seconds=1200`, LLM rate limit, pool flags, skill bindings (`api-recon`, `api-security`) | `verify/doctor.sh` parity checks |
| 5 | `scripts/verify.sh`, `scripts/readiness.sh`, `verify/doctor.sh`, `scripts/selftest.sh` | invariants (pin, env, bind, compose), runtime posture, 47 parity checks vs `verify/parity.json`, and a red/green self-test of the gate | see [End-to-end](#end-to-end-what-green-looks-like) |
| 6 | `scripts/artex-run.sh --target URL --goal-file ...` | creates a task with a scope, waits for a terminal state, exports `<reports>/task-<id>-<ts>.md.zip` | report zip exists; `scripts/audit-egress.sh --task <id>` shows hosts; `scripts/cost.sh --task <id>` shows tokens/cost |
| 7 | `scripts/export-brain.sh --all --apply`, `scripts/backup.sh` | marks the run durable outside the lab; snapshot Postgres + keys + data | snapshot passes `--verify-only`; vault note in `~/brain/20 Areas/` |

## End-to-end: what "green" looks like

After step 5 (fresh run on the reference host, 2026-12-26, ARTEX v0.7.2):

```
verify: source=1418228 env=600 sandbox=off compose=valid
readiness: OK
doctor: parity OK (47 checks)
selftest: 10 ok, 0 failed
```

`readiness.sh` reports `OK` with five expected warnings (not failures):
`sandbox OFF` · `runner not used while sandbox off` · `egress-guard OFF` ·
`llm failover no-op (1 profile)` · `notify no channel`.

One real run on the reference host (target `example.test`,
`all-rounder-bugbounty.md`, timeout 3600 s, `reasoning_effort=high`):
`done` · 13/13 goals · 35 min · 284 LLM calls · 13.4M input tokens · $0.49
list · 1 medium finding (accepted-boundary HTTP 500).

To exercise the lab's own target instead: `scripts/target.sh` starts
`juice-shop` behind the `target` profile (no host port), then point
`--target http://juice-shop:3000`.

## Requirements

- Linux host with Docker Engine and Docker Compose v2 (>= 2.24.4; the compose
  files use the `conditions` healthcheck syntax).
- Outbound HTTPS during setup: GitHub (clone), a container registry/apt for the
  image build, and your LLM provider. After setup only the provider (and, in
  `sandbox=off`, target hosts) are contacted.
- ~10 GB free disk for images (`artex:local` is ~6 GB), plus backups and task
  data. `scripts/prune.sh` and `scripts/archive-and-prune.sh` reclaim disk.
- Optional: systemd **user** session for the daily backup timer.

## Quickstart (loopback UI)

```bash
git clone https://github.com/momokii/artex-lab-setup.git && cd artex-lab-setup

./scripts/bootstrap.sh                 # clone ARTEX at the pinned commit + artex/.env
$EDITOR artex/.env                     # set OPENAI_API_KEY (or ANTHROPIC_API_KEY) + provider/model/base URL
./scripts/up.sh                        # build + start (first build is slow: Go, Node, Chromium)
./scripts/api-setup.sh                 # admin password, LLM profile, session JWT
./scripts/seed-config.sh               # workers, run_seconds, rate limit, skill bindings
./scripts/install-backup-timer.sh      # daily backup timer (systemd --user)
./scripts/backup.sh                    # first verified snapshot
./scripts/verify.sh && ./scripts/readiness.sh && ./verify/doctor.sh
```

### Opt-in Tailnet UI instead of loopback

```bash
# artex/.env: ARTEX_TAILNET_IP=<your tailscale0 address>  ARTEX_TAILNET_PORT=8790
ARTEX_TAILNET=1 ./scripts/up.sh
ARTEX_TAILNET=1 ./scripts/api-setup.sh && ARTEX_TAILNET=1 ./scripts/seed-config.sh
./scripts/install-backup-timer.sh && ./scripts/backup.sh
ARTEX_TAILNET=1 ./scripts/verify.sh && ARTEX_TAILNET=1 ./verify/doctor.sh
```

The overlay publishes the UI only on that one tailnet address; `0.0.0.0` is
never used.

## Running an assessment

```bash
# recommended default template (v6.1); other templates: scripts/goals/README.md
ARTEX_TAILNET=1 ./scripts/artex-run.sh \
  --target https://your-host.example \
  --goal-file scripts/goals/all-rounder-bugbounty.md \
  --name "your-host — bugbounty" --timeout 3600

./scripts/audit-egress.sh --task <id>     # which hosts did the worker actually contact?
./scripts/cost.sh --task <id>             # calls, tokens, cache hit, list cost
./scripts/export-brain.sh --task <id> --apply   # optional: keep the result in ~/brain
```

- `--target` is the scope: the runner adds the host, resolves it and approves
  the address. There is **no host allowlist**; cloud metadata/link-local
  addresses are refused. Only name assets you own or are authorised to test.
- `--timeout` is a per-task deadline in seconds (the task also stops early when
  all goals are proven — `done`). `--render-only` prints the rendered goal
  without creating a task.
- `--goal-file` renders a Markdown template with a `## Goal text` section and
  substitutes `{{TARGET}}`.
- Goal templates: `all-rounder-bugbounty` (recommended), `all-rounder` (general
  13-area WSTG with a 5-stage method), `comprehensive` (7 areas), `quick-site`
  (4 areas, static sites), `fact-closured` (4 areas), `per-class/*` (one class).
  See [`scripts/goals/README.md`](scripts/goals/README.md) for when to use each
  and measured cost/time.

### Execution modes

| | `ARTEX_SANDBOX=required` | `ARTEX_SANDBOX=off` (this lab default) |
|---|---|---|
| Worker | `artex-worker` container per task, `artex-egress-proxy` per task | agent tools run inside the panel container |
| Egress | deny-by-default, task scope only, metadata/RFC1918/loopback blocked | **unrestricted** (only your discipline and the prompt's rules) |
| Isolation | read-only rootfs, dropped caps, no secrets mounted | none beyond the panel container |
| Readiness | `sandbox`/`runner` PASS | `sandbox OFF`, `runner not used` warnings |

Switch with `ARTEX_SANDBOX` in `artex/.env` then `./scripts/up.sh`; both modes
pass `verify.sh`/`doctor.sh`. `off` is the explicit degraded mode used while
testing in this lab; use `required` whenever the target or the operator
workflow needs enforced scope. `scripts/egress-guard` (host firewall allowlist)
is separate and stays off unless you opt in — see `CONFIGURATION.md`.

## Documents

| File | Read it when |
|---|---|
| [`AGENTS.md`](AGENTS.md) | you are an agent: rules, order of operations, what must never happen |
| [`SETUP.md`](SETUP.md) | installing on a new machine, step by step, with expected output |
| [`CONFIGURATION.md`](CONFIGURATION.md) | the reference value of any setting, where it lives, how to check it |
| [`RUNBOOK.md`](RUNBOOK.md) | day-to-day operation, backup/restore, disk reclamation, session refresh |
| [`TROUBLESHOOTING.md`](TROUBLESHOOTING.md) | something failed — symptom, cause, fix |
| [`PROVENANCE.md`](PROVENANCE.md) | trusting the source: tag, commit, artifacts, SBOM, licence, upgrade history |
| [`SECURITY.md`](SECURITY.md) | authorised-use rules, reporting, what this repo never contains |
| [`scripts/goals/README.md`](scripts/goals/README.md) | choosing a goal template; measured cost/time; stop rules |

## Layout

```
scripts/                 runtime scripts (bootstrap, up/down, run, verify, readiness, selftest, ...)
scripts/goals/           goal templates: all-rounder-bugbounty (v6.1), all-rounder, quick-site,
                         comprehensive, fact-closured, per-class/*
scripts/lib/             shared bash + python helpers
scripts/wordlists/       common.txt (SecLists, MIT) mounted read-only at /wordlists in the panel
scripts/install-jwt-tool.sh  optional: fetch jwt_tool (GPL-3.0) into the panel data volume
scripts/artex-suite.sh   one task per class (finite goals) for one target
scripts/sync-from-reference.sh  copy lab scripts into this repo, diff first
docker-compose.lab.yml   core overlay (target profile, healthcheck, log caps, wordlist mount)
docker-compose.tailnet.yml  opt-in overlay: UI on the tailscale0 address only
config/lab.env.example   every env variable with its reference value; secrets blanked
verify/doctor.sh         compares the live deployment with verify/parity.json
verify/parity.json       the reference values, as data
```

State and secrets never enter this repository: `artex/.env`, `keys/`, `artex/`
(checkout), `backups/`, `reports/` are ignored locally and excluded here.

## Status and known limits

Honest status: the parity check (47 checks) was built and run on the reference
host; it has **not** yet been exercised on a second, truly empty machine. The
restore procedure in `RUNBOOK.md` is written but has not been executed.

Known limits, by design or architecture:

- `llm failover` is a no-op with a single profile (needs a second provider key).
- `notify` has no channel: findings stay in the panel and the exported report.
- `egress-guard` is off (host-firewall allowlist; opt-in).
- In `sandbox=required` finding traffic bindings stay 0 (the worker's proxy does
  not record); the task's egress audit is on the runner. In `sandbox=off` there
  is no per-task egress audit.
- The retester cannot run (`ExecInSandbox` needs a TaskID), archive needs S3,
  and `done` is not guaranteed — a task may settle `timeout` with findings
  inside the budget window.
- Model notes: `deepseek-v4.1-flash` is an alias that follows the provider's
  current snapshot; `reasoning_effort=high` is the tested default.

## Safety, licence and provenance

- **Authorised targets only.** This is an offensive tool. The runner approves
  the host you pass; it cannot know whether you are allowed to test it. The
  operator owns that decision (`SECURITY.md`).
- ARTEX is AGPL-3.0; this repository's own scripts and docs are MIT
  ([`LICENSE`](LICENSE)). ARTEX is not vendored.
- Pinned to `v0.7.2` — see [`PROVENANCE.md`](PROVENANCE.md) for why a community
  continuation is treated as a third party you pin and isolate.
