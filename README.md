# artex-lab-setup

Reproducible, end-to-end setup for **ARTEX v0.7.1** as it runs on this VM: an
isolated offensive-security lab with a hard sandbox, an egress allowlist per task,
a cost/behaviour budget, and a durable record of results.

This repository is **documentation plus the exact scripts**, not the ARTEX source.
It exists so another machine — or another agent — can reproduce the same
deployment and then *check* the copy against the reference values.

Status, honestly: the parity check below was built and run on the reference host
(47 checks, passing). It has **not** yet been exercised on a second, truly empty
machine, and the restore procedure in `RUNBOOK.md` has been written but not
executed.

```
ARTEX source : https://github.com/BaaRai/ARTEX  tag v0.7.1  commit 6479ed70f339057118e32b93df238850eed658b7
License      : AGPL-3.0 (ARTEX), this repo's scripts are copied from the lab
Status       : BaaRai is a COMMUNITY CONTINUATION, not the official project
```

## What this gives you

| | |
|---|---|
| Isolation | UI on loopback by default (opt-in Tailnet overlay), target with no host port, one ephemeral sandbox per task |
| Cost control | task budget 30M tokens, per-intent budget 450k/30 turns, provider rate limit 3 req/s; `scripts/cost.sh` shows what a run cost (~$1.1 for a 2 h all-rounder) |
| Truth | findings are expected to carry the raw request/response they were proven with; the per-task egress audit proves scope |
| Verifiability | `verify.sh` (invariants), `readiness.sh` (runtime config), `selftest.sh` (gate can fail), `verify/doctor.sh` (parity with the reference) |
| Durability | daily verified backup (checksums + `pg_restore -l`, not encrypted), optional Obsidian export, disk reclamation that refuses to delete anything not already archived |

## Quickstart (short commands; the first build takes tens of minutes)

```bash
git clone https://github.com/momokii/artex-lab-setup.git && cd artex-lab-setup

./scripts/bootstrap.sh                 # clones ARTEX at the pinned commit, writes artex/.env
$EDITOR artex/.env                     # set OPENAI_API_KEY (or ANTHROPIC_API_KEY)
./scripts/up.sh                        # build + start (first build is slow: Go, Node and Chromium are built)
./scripts/api-setup.sh                 # admin password + LLM profile (+ rate limit)
./scripts/seed-config.sh               # agents, workers, pool, rate limit, skill bindings
./scripts/install-backup-timer.sh      # daily backup timer (readiness checks it)
./scripts/backup.sh                    # first snapshot (readiness checks it)
./scripts/verify.sh && ./scripts/readiness.sh
./verify/doctor.sh                     # parity with the reference deployment
```

With the opt-in Tailnet UI instead of loopback:

```bash
# artex/.env: ARTEX_TAILNET_IP=<your tailscale0 address>  ARTEX_TAILNET_PORT=8790
ARTEX_TAILNET=1 ./scripts/up.sh
ARTEX_TAILNET=1 ./scripts/api-setup.sh && ARTEX_TAILNET=1 ./scripts/seed-config.sh
./scripts/install-backup-timer.sh && ./scripts/backup.sh
ARTEX_TAILNET=1 ./scripts/verify.sh
```

Run one assessment and read the result:

```bash
./scripts/target.sh                                        # optional lab target
ARTEX_TAILNET=1 ./scripts/artex-run.sh --target http://juice-shop:3000 \
  --goal-file scripts/goals/all-rounder.md --timeout 7200
./scripts/audit-egress.sh --task <id>                      # scope proof
```

## Documents

| File | Read it when |
|---|---|
| [`AGENTS.md`](AGENTS.md) | you are an agent: rules, order of operations, what must never happen |
| [`SETUP.md`](SETUP.md) | you are installing on a new machine, step by step, with the expected output of each step |
| [`CONFIGURATION.md`](CONFIGURATION.md) | you need the reference value of any setting, where it lives, and how to check it |
| [`RUNBOOK.md`](RUNBOOK.md) | day-to-day operation, backup/restore, disk reclamation, session refresh |
| [`TROUBLESHOOTING.md`](TROUBLESHOOTING.md) | something failed; each entry has the symptom, the cause, and the fix |
| [`PROVENANCE.md`](PROVENANCE.md) | you need to trust the source: tag, commit, artifacts, SBOM, licence, risks |
| [`SECURITY.md`](SECURITY.md) | authorised-use rules, how to report a problem, what this repo never contains |

## Layout

```
scripts/                 runtime scripts (bootstrap, up/down, run, verify, readiness, selftest, ...)
scripts/goals/           goal templates: all-rounder (13 WSTG areas), all-rounder-bugbounty, quick-site, comprehensive, fact-closured, per-class
scripts/lib/             shared bash + python helpers
scripts/wordlists/       common.txt (SecLists MIT) mounted read-only at /wordlists in the panel
scripts/install-jwt-tool.sh  optional: fetch jwt_tool (GPL-3.0) into the panel data volume
scripts/artex-suite.sh   one task per class (finite goals) for a single target
scripts/sync-from-reference.sh  copy scripts from the reference lab, diff first
docker-compose.lab.yml   lab overlay: target with no host port, healthcheck, log caps
docker-compose.tailnet.yml  opt-in overlay: UI on the tailscale0 address only
config/lab.env.example   every variable with its reference value; secrets blanked
verify/doctor.sh         compares the live deployment with verify/parity.json
verify/parity.json       the reference values, as data
```

## What this repository is not

- Not the ARTEX source, and not a fork of it. `artex/` is cloned by `bootstrap.sh`.
- Not a production deployment guide: the target is a deliberately vulnerable app
  and ARTEX is an offensive tool. Only test systems you own or are authorised to test.
- Not a place for results. Findings, reports and task data stay outside this repo
  (see `RUNBOOK.md`); nothing secret or stateful is committed here.
