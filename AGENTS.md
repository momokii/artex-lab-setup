# AGENTS.md — artex-lab-setup

Instructions for an agent asked to install, reproduce or operate this lab.
Follow the order. Do not improvise around a failure — every known failure has an
entry in `TROUBLESHOOTING.md`.

## The one rule that matters

**Never guess a configuration value.** Every value has a reference in
`verify/parity.json` and a check in `verify/doctor.sh`. If something differs, fix
it — do not adjust the expectation.

## Order of operations

1. **Read** `README.md`, `SETUP.md`, `CONFIGURATION.md`. Do not start until you
   know which profile you are installing: loopback (default) or Tailnet (opt-in).
2. **Bootstrap.** `./scripts/bootstrap.sh`
   - Clones `BaaRai/ARTEX` at tag `v0.7.1`, commit `6479ed70…`; refuses any other commit.
   - Copies `.env.example` → `.env`, enforces the invariants, and **generates**
     `POSTGRES_PASSWORD` and `ARTEX_RUNNER_TOKEN`. Without the runner token
     `docker-compose.yml` refuses to start.
   - Creates `data/` and `keys/` (mode 700) so Docker does not create them as root.
3. **Secret.** Ask the human to put a provider key in `artex/.env`
   (`OPENAI_API_KEY` or `ANTHROPIC_API_KEY`). **Never** ask for the key in chat and
   never write it into this repository.
4. **Start.** `./scripts/up.sh` (add `ARTEX_TAILNET=1` only if the Tailnet profile
   was configured). First build takes many minutes.
5. **Admin + LLM profile.** `./scripts/api-setup.sh`
   - Writes the admin password to `.lab-admin-password` (mode 600) and the session
     to `.lab-jwt` (mode 600). Neither is ever copied into this repository.
   - Creates the profile with `session_header_key=x-opencode-session` when the base
     URL is OpenCode, and with an explicit rate limit.
6. **Seed the rest.** `./scripts/seed-config.sh`
   - `agents.run_seconds=1200`, `workers=3`, pool + bind fallback, profile rate
     limit, skill bindings (`api-recon`, `api-security`). Idempotent.
7. **Verify.** In this order, all must pass:
   ```bash
   ./scripts/verify.sh        # pin, bind, sandbox, ports
   ./scripts/readiness.sh     # runtime config (12 checks)
   ./scripts/selftest.sh      # proves the readiness gate can fail
   ./verify/doctor.sh         # parity with the reference deployment
   ```
8. **Only then** run a task (see `RUNBOOK.md`).

## What must never happen

- Committing `.env`, `keys/`, `data/`, `reports/`, `backups/`, `.lab-jwt`,
  `.lab-admin-password`, or any API key, token or password.
- Changing `artex/` source or its pinned commit. If a behaviour must change, change
  configuration or a script in this repo, not the vendored source.
- Binding the UI to `0.0.0.0`. Tailnet exposure is opt-in, address-specific, and
  documented in `CONFIGURATION.md`.
- Pointing the tool at a host the operator does not own or is not authorised to
  test. There is no host allowlist: `--target` is the approval, so ownership is
  the operator's responsibility. Metadata/link-local is refused automatically.
- `docker compose down -v`, `prune --apply` outside `egress-audit`, or deleting
  `data/keys` without explicit human approval.
- Reporting a run as successful because it returned findings. Success is defined in
  `RUNBOOK.md`.

## How to know you are done

`verify/doctor.sh` exits 0 **and** `readiness.sh` exits 0. Report the output of
both, verbatim. If a check cannot pass because a human must supply something (a
provider key, a Tailnet address), say which check and stop there.
