# Security policy

This repository configures **offensive security tooling** (ARTEX) in an isolated
lab. Treat it like Metasploit or Cobalt Strike: powerful, dual-use, and not
something to expose.

## Authorised use only

Run this lab only against systems you own or have written permission to test. The
default setup targets a deliberately vulnerable container on an internal Docker
network; nothing in this repository authorises testing any other host. Pointing it
at a third party is a criminal offence in most jurisdictions and is not a supported
use.

## Reporting a vulnerability

This is a personal lab repository, not a maintained product:

- **In this repository** (scripts, docs, `verify/doctor.sh`): open an issue with
  the affected file, the command, and the observed vs expected output. Do not
  include secrets, target data, or a working exploit against a third party.
- **In ARTEX itself**: report upstream to `https://github.com/BaaRai/ARTEX`. That
  project is a community continuation of a closed original; its `SECURITY.md`
  supports only the latest release, and not forks or custom builds. This
  repository is neither.
- **In a target you assessed**: report to that target's owner. Findings from this
  lab are stored outside the repository (see `RUNBOOK.md`) for that reason.

There is no bug bounty and no response-time commitment.

## What this repository will never contain

- API keys, tokens, passwords, session cookies, or `.env` files.
- Task data, captured traffic, or reports (they live outside the repo and are
  gitignored).
- A vendored copy of ARTEX. `scripts/bootstrap.sh` clones it at a pinned commit.

If you find any of the above committed, treat it as a vulnerability and report it
before using the repository.

## Hard limits the setup enforces

| Limit | Where |
|---|---|
| UI on loopback by default; Tailnet only via an address-specific opt-in overlay | `docker-compose.tailnet.yml`, `scripts/verify.sh` |
| Per-task sandbox and egress proxy when `ARTEX_SANDBOX=required`; **this lab currently runs `off`** (degraded: unrestricted egress, no task isolation) | `CONFIGURATION.md` |
| Budget per task and per intent; provider rate limit | `CONFIGURATION.md` |
| No production credentials, no Tailnet routes for the target | `AGENTS.md` |

## Known limits that a user must understand

`finding_traffic_bindings` stays empty, the retester cannot run under the sandbox,
task archiving requires S3, and `done` is not guaranteed. These are documented in
`CONFIGURATION.md` ("Known architectural limits") — read them before you trust an
empty finding list.
