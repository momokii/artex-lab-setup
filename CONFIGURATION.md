# CONFIGURATION — every reference value, where it lives, how to check it

Values live in three places and it matters which:

| Layer | Where | Survives a rebuild? | Set by |
|---|---|---|---|
| **File** | `artex/.env` | yes | `bootstrap.sh` (invariants, secrets) + you (provider key) |
| **Compose** | `docker-compose.lab.yml`, `docker-compose.tailnet.yml` | yes (in this repo) | this repo |
| **Runtime state** | PostgreSQL tables + `/api/settings` + `/api/agents` | yes, inside the `pgdata` volume | `api-setup.sh`, `seed-config.sh` |

A fresh machine that only copies `.env` will differ from the reference: the
runtime layer must be seeded too. That is what `scripts/seed-config.sh` is for.

## Isolation and exposure

| Setting | Reference | Layer | Check |
|---|---|---|---|
| `ARTEX_BIND_ADDR` | `127.0.0.1` | file | `grep '^ARTEX_BIND_ADDR=' artex/.env` |
| UI publish, loopback profile | `127.0.0.1:8787` | compose | `./scripts/verify.sh` |
| UI publish, tailnet profile | `<tailscale0 ip>:8790` | file + overlay | `ARTEX_TAILNET=1 ./scripts/verify.sh` |
| Recording proxy | `127.0.0.1:8788` only | compose | `docker compose ... config \| grep -A3 8788` |
| Lab target | no host port, `expose: 3000` | overlay | `./scripts/verify.sh` → `juice-shop-ports=none` |
| `ARTEX_SANDBOX` | `off` (deliberate degraded mode) | file | `docker exec artex-artex-1 printenv ARTEX_SANDBOX` |
| `ARTEX_NOISE_PROFILE` | `quiet` (2 req/s per host) | file | `... printenv ARTEX_NOISE_PROFILE` |
| `ARTEX_DNS_RESOLVERS` | `off` (fail-closed) | file + overlay | `... printenv ARTEX_DNS_RESOLVERS`; log line `[enrich] DNS enrichment disabled` |
| `egress-guard` | **off** (deliberate) | not deployed | `readiness.sh` → `WARN egress-guard` |

`ARTEX_SANDBOX=off` is the explicit degraded mode: no per-task worker container
and no per-task egress proxy, so agent tools run in the panel container with
unrestricted network — any target, no scope confinement. `readiness.sh` reports
it as a WARN (`sandbox`, `runner`, `egress-guard`). What it costs: no task
isolation, no egress audit log, and a task typed in the UI can reach anything —
ownership is the operator's responsibility. `required` restores the per-task
sandbox and egress proxy (`ARTEX_SANDBOX=required` in `artex/.env`, then
`./scripts/up.sh`).

Why `DNS_RESOLVERS=off`: enrichment resolves target names outside the recording
proxy (`enrich/enrich.go:258` calls it "ungated"), so a DNS query would leave the
box without passing the egress allowlist. Trade-off: less asset enrichment.

## Budget, scale, and the arithmetic that matters

| Setting | Reference | Layer | Check |
|---|---|---|---|
| `ARTEX_TASK_BUDGET_TOKENS` | `30000000` | file | `... printenv ARTEX_TASK_BUDGET_TOKENS` |
| `ARTEX_INTENT_BUDGET_TOKENS` | `450000` | file | `... printenv` |
| `ARTEX_INTENT_BUDGET_TURNS` | `30` | file | `... printenv` |
| `workers` | `3` | settings API | `curl -K auth.conf $UI/api/settings \| jq .workers` |
| `agents.run_seconds` | `1200` | DB / agents API | `psql -c "select key,run_seconds from agents"` |
| `llm_pool_enabled` + `bind_fallback` | `true` + `true` | settings API | `readiness.sh` → `llm failover` |
| Profile rate limit | `3`/s, `120`/min | DB / profiles API | `readiness.sh` → `llm limit` |
| Content wordlist | `/wordlists/common.txt` (read-only, from `scripts/wordlists/`) | lab overlay | `docker exec artex-artex-1 ls /wordlists` |
| jwt_tool (optional) | `/app/data/tools/jwt_tool/jwt_tool.py` (`PYTHONPATH=…/pylibs`) | `./scripts/install-jwt-tool.sh` | `docker exec artex-artex-1 ls /app/data/tools/jwt_tool` |

The rule behind these numbers:

```
wrap-up reserve = max(5% of task budget, 20k) = 1.5M at 30M
in-flight drain at settle ≤ workers × intent budget = 3 × 450k = 1.35M  <  1.5M
(raised 2026-12-16 from 250000/16 to 400000/24, then 2026-12-17 to 450000/30:
intents exhausted during preparation before any probe — task 55, 57–59)
```

If the drain crosses the reserve, the settling run skips the final planner round —
the only round that closes goals from facts — and every task ends `timeout` with
its goals open. `readiness.sh` fails on `dispatch math` when the inequality breaks.

`run_seconds=1200` is the other half: a worker intent must be able to *end* before
the task deadline, otherwise the planner never gets a turn. Setting it equal to the
task timeout (3600) is why earlier runs never closed a single goal.

## Model

| Setting | Reference | Layer | Check |
|---|---|---|---|
| `ARTEX_LLM_PROVIDER` | `openai` | file | `grep '^ARTEX_LLM_PROVIDER' artex/.env` |
| `ARTEX_LLM_BASE_URL` | `https://opencode.ai/inference/go/openai/v1` | file | `grep '^ARTEX_LLM_BASE_URL'` |
| `ARTEX_LLM_MODEL` | `deepseek-v4.1-flash` | file | `grep '^ARTEX_LLM_MODEL'` |
| `session_header_key` | `x-opencode-session` (OpenCode only) | DB profile | `curl -K auth.conf $UI/api/llm/profiles` |
| context / max tokens | `1000`K / `32768` | DB profile | same |
| `reasoning_effort` | `high` (dicoba `max` 18 Des → latensi +53%, output +79%, task timeout 1/13 goal; dibalikkan) | DB profile | `GET /api/llm/profiles` → `.profiles[0].reasoning_effort`; `POST /api/llm/test {"profile_id":5}` → `ok:true` |
| failover | pool enabled; **no-op with one profile** (`server/llmpool.go:312`) | settings | `readiness.sh` → `WARN llm failover` |

`ARTEX_LLM_MODEL=deepseek-v4.1-flash` is an **alias without a version suffix**: the
provider maps it to its current snapshot, so the lab follows the provider's
latest release without a config change. On 2026-12-15 the provider listed it as
"DeepSeek V4.1 Flash 1214", canonical_id `deepseek/deepseek-v4.1-flash-1214`,
released 2026-12-14. Check with:

```bash
docker exec artex-artex-1 sh -c 'curl -sS -H "Authorization: Bearer $OPENAI_API_KEY" "$ARTEX_LLM_BASE_URL/models"' | grep -o '"name":"[^"]*"'
```

The records in `llm_usage` store the alias (`deepseek-v4.1-flash`), not the
snapshot name. Any OpenAI-compatible endpoint works. For Anthropic use `ARTEX_LLM_PROVIDER=anthropic`
and no `/v1` in the base URL; for keyless Ollama add the server to
`ARTEX_LLM_PRIVATE_ENDPOINTS`.

## Skills

| Skill | Bound to | Layer | Check |
|---|---|---|---|
| `api-recon` | `worker`, `pentest` | `agent_skill_visibility` | `seed-config.sh` → `skill bindings` |
| `api-security` | `worker`, `pentest` | same | same |

12 skills ship in `/app/skills`, but an agent only sees the ones bound in
`agent_skill_visibility` (`agent/assembly.go:55-70`). Binding is idempotent in
`seed-config.sh`; there is no API route for it.

Skills left unbound because they need a sidecar or source that this lab does not
have: `ghidra`, `codeaudit`, `patch-diff`, `bbot-recon` (cross-host recon is out of
scope for a single-target lab).

## Operations

| Setting | Reference | Layer | Check |
|---|---|---|---|
| Backup cadence | daily 03:30, `--keep 3 --prune` | systemd user unit | `systemctl --user list-timers artex-backup.timer` |
| Snapshot contents | `postgres.dump`, `keys.tar.gz`, `data.tar.gz`, `env.backup`, `SHA256SUMS` | filesystem | `./scripts/backup.sh --verify-only` |
| Session lifetime | 7 days (`server/auth.go:31`) | JWT | 401 means: run `api-setup.sh` |
| Log caps | json-file 10–20 MB × 3 | compose | `docker inspect artex-artex-1 --format '{{.HostConfig.LogConfig}}'` |

## The three warnings you will always see

| Warning | Why it is accepted |
|---|---|
| `egress-guard OFF` | With `ARTEX_SANDBOX=required` the per-task egress proxy already enforces the task allowlist and blocks RFC1918/CGNAT/loopback/metadata; with `off` (this lab) there is no proxy at all. Enabling the guard edits the host firewall (`DOCKER-USER`), so it stays opt-in. |
| `llm failover` no-op | A pool needs ≥2 profiles (`server/llmpool.go:312`). With one provider key there is no second profile to fall back to. |
| `notify` empty | No notification endpoint is configured; findings stay in the panel and in exported reports. |

## Known architectural limits (not misconfiguration)

| Limit | Cause |
|---|---|
| Traffic bindings stay 0 | Workers reach the target through the per-task egress proxy; only the panel's recording proxy stores exchanges (`sandbox/validate.go:73-77`, `sandbox/docker.go:554-559`). |
| Retester cannot run | A retest is a conversation without a `TaskID`; `ExecInSandbox` refuses it (`agent/sandbox.go:94-96`). |
| No S3 archive | `archivestore/s3.go:45-47` returns `nil` for the local backend, so retention is manual (`archive-and-prune.sh`). |
| `done` is not guaranteed | A finding cannot close a goal without a traffic binding; only facts can. See `RUNBOOK.md`. |
