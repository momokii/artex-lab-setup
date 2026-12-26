# Provenance — which ARTEX, and how much to trust it

Read this before installing. The short version: the software is genuine and it
works, but it is a **community continuation of a project whose author shut it
down**, so it is a third party you pin and isolate, not an official tool.

## Licence

This repository's own scripts and docs: MIT (see `LICENSE`). ARTEX is not
vendored — `bootstrap.sh` clones it, and ARTEX is AGPL-3.0. Shipping a modified
ARTEX as a service triggers AGPL obligations; this repo only configures it.

## What is pinned

| | |
|---|---|
| Repository | `https://github.com/BaaRai/ARTEX` |
| Tag | `v0.7.2` (annotated tag `157d373e…`) |
| Commit | `1418228fc374b9df6bcb2fa1dded695571bf7ceb` |
| Released | 2026-12-14 |
| Release assets | 5 platform binaries, `SHA256SUMS`, SBOM `artex-v0.7.2.cdx.json` (CycloneDX), each with a `sha256:` digest |
| Licence | AGPL-3.0 |
| Container images | built locally from the pinned source; the Go/Node builder images and the lab target image are digest-pinned, but the worker/runner/egress-proxy images build on `debian:bookworm-slim` **without** a digest pin — those three depend on the tag at build time |

`scripts/bootstrap.sh` clones exactly this tag and **refuses to continue** if
`git rev-parse HEAD` is anything else.

## How to verify the artefacts yourself

```bash
curl -sS https://api.github.com/repos/BaaRai/ARTEX/releases/tags/v0.7.2 \
  | grep -E '"(name|digest)"'
git -C artex rev-parse HEAD          # must be 1418228...
git -C artex describe --tags --exact-match   # must be v0.7.2
```

Optional, stronger: download `SHA256SUMS` and the Linux binary, compare digests,
and diff the SBOM component list against `go.mod` in the checkout.

## What the upstream history actually is

- The root commit `0ef8561` (2026-07-26) belongs to the original author,
  **Autumn-27**. Verified through the GitHub API, **not** in the local checkout:
  `bootstrap.sh` clones with `--depth 1`, so `git log` locally shows one commit.
- On **2026-10-08** the original author announced the project would stop and go
  closed source, citing malicious misuse. `Autumn-27/ARTEX` returns 404.
- `BaaRai/ARTEX` is **not** a GitHub fork object (`fork: false`, no parent). It
  carries the original history plus thousands of commits and calls itself a
  "community continuation". It was pushed on the same day the original closed.
- `main` runs hundreds of commits ahead of `v0.7.2`. **Never track `main`**; the
  pin is the tag.

## Upgrade history

- Pinned 2026-12-13: **`v0.7.1`** (commit `6479ed70…`, released 2026-12-01).
- Upgraded **2026-12-26** to **`v0.7.2`** (commit `1418228f…`, released
  2026-12-14, annotated tag `157d373e…`): a large security-hardening release
  (sandbox / egress / target-gate fixes, new `record_fact` provenance check,
  new worker-prompt default version, auth password moved to the users table).
  Steps done: fetch tag → checkout → update `bootstrap.sh` / `verify.sh` /
  `parity.json` → rebuild the four local images (`artex`, `artex-runner`,
  `artex-worker`, `artex-egress-proxy`) → recreate the stack → refresh the API
  session (`api-setup.sh`) → `verify.sh`, `doctor.sh`, `readiness.sh`,
  `selftest.sh` all pass.
- Never track `main`; the pin is a tag.

## Two concrete trust notes

1. `go.mod` replaces the agent SDK: `Autumn-27/norma => BaaRai/Norma v0.4.13`.
   One maintainer controls both the framework and the SDK it runs on.
2. Upstream's `install.sh` pipes `get.docker.com` into a shell and is unpinned.
   This setup **does not use it**: the stack is plain `docker compose`.

## Why these caveats are in a setup repository

Because the isolation choices in `CONFIGURATION.md` only make sense in this light:
sandbox `required` (per-task worker + egress proxy) or the explicit degraded
`off`, no production credentials, loopback by default. If the software were
official and audited, half of them would be optional. They are not optional here.

## Verification status of this repository's claims

Every version, commit and digest above was checked against the GitHub API and the
local checkout when this repository was written (2026-12-13). If you read this
much later, re-run the `curl` above before trusting the pin.
