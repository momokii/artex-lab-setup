# Goal: all-rounder — bug bounty (hasil benchmark 2026-12-15)

> **Jangan pakai template ini pada aset yang bukan milikmu.** Kalimat
> "the operator has authorized this assessment" adalah pernyataan operator,
> bukan verifikasi teknis.

## Why this template exists

Ini **teks yang menang benchmark** lima prompt all-rounder di juice-shop
(2026-12-15, 5 task paralel, 20 menit, model dan setelan sama). Hasilnya:

| Prompt | Temuan | C/H/M/L | High-value | % high | Biaya list | $/high-value |
|---|---|---|---|---|---|---|
| **wstg13-v1 (ini)** | 8 | **2/3/3/0** | **5** | **63%** | $0,15 | **$0,030** |
| e2e-v2 | 10 | 0/5/4/1 | 5 | 50% | $0,15 | $0,030 |
| latest-v3 | 9 | 0/3/4/2 | 3 | 33% | $0,14 | $0,047 |
| orig10 | 4 | 1/1/2/0 | 2 | 50% | $0,17 | $0,085 |
| comprehensive7 | 12 | 0/2/9/1 | 2 | 17% | $0,12 | $0,060 |

Yang ditemukan: default admin credential (`admin@juice-sh.op / admin123`),
SQLi login → admin JWT, BFLA `/rest/user/authentication-details`, BOLA
`/api/Users`, SQLi `/rest/products/search`, plus 3 medium (path traversal
`/ftp`, BOLA `BasketItems`, `Complaints`). Nol low/noise.

Alasan dipilih: high-value terbanyak (5, termasuk 2 critical), rasio high 63%
tertinggi, 0 low, biaya per high-value terendah ($0,030), temuan pertama +4,3
menit. Catatan: n=1 per prompt, 20 menit, rate limit LLM dibagi 5 task; ulangi
bila ingin konfirmasi. Sumber data:
`~/cybersec/research/artex-prompt-benchmark-juice-shop-2026-12-15.md`.

Cakupan: 13 kategori OWASP WSTG (134 test case), tiap area ditutup `record_fact`
+ `prove_goal`, finding difile segera dengan bukti control-vs-payload, bukti
minimal non-destruktif (tanpa ekstraksi penuh, tanpa DoS/brute force, maks 3
objek asing).

## Goal text

Assess {{TARGET}} only. The operator has authorized this assessment of their own
asset. This is a full-coverage, non-destructive security assessment: find every
weakness that can be proven on this asset and prove each one with the smallest
proof of concept, never damaging the target or its data.

### Rules of engagement

- All HTTP methods are permitted (GET, HEAD, POST, PUT, PATCH, DELETE, OPTIONS).
- Hard limits: at most 2 requests per second; no DoS, flood, fuzz loop, stress
  test, or resource-exhaustion attempt; no credential brute force or credential
  stuffing (a couple of common default pairs is the maximum); never delete,
  overwrite, corrupt or mass-modify data you did not create.
- If the target answers 429 or 503, stop that route immediately, record it as
  throttled, and move on. Do not retry just to see if it recovers.
- Testing bounds: prove a state-changing mechanism on your own object or account
  first; to confirm reach into another object, touch at most three non-owned
  objects, prefer reversible values, restore originals where possible, record
  every touched object ID in the evidence, and clean up records you created.
- Stop at the first evidence that proves the flaw. Do not turn a proof into full
  extraction, do not dump data, do not persist an exploit, do not open a shell
  beyond the single command that proves execution, and do not chain further than
  the demonstration needs. Quote only the minimum bytes needed to prove access
  and redact what is not needed.

### Probe budget — live requests before reading

- Each run has a limited token and turn budget (about 450k tokens / 30 turns). A
  run that ends after preparation with zero live requests is wasted work. Make at
  most 2 preparation steps (docs, route list) before your first live request,
  then keep probing.
- One batched probe script per step (many bounded requests, <=2 req/s) beats one
  request per turn.
- Never print a whole document into context: save HTML/JS/OpenAPI files (>20 KB)
  to disk and `grep` only what you need (routes, methods, params, "must be",
  "between", "max", "limit", "length", auth).
- When half the budget is gone, stop opening new surface and finish the probes
  for the area you are in.

### Proof standard (what makes a finding real)

A finding is only real when it is proven by a control request and a payload
request whose responses differ in the way that demonstrates the flaw (status,
body, header, timing, or a side effect you caused). Every finding needs:

- the raw request and the raw response of both the control and the payload;
- the measured outcome as a number with its denominator (for example "9 of 9
  payloads returned 500; control returned 200", "1 of 4 ids returned another
  user's row; 3 returned 403");
- the proof basis: executed-live, executed-lab, or static-analysis-unexecuted;
- the affected asset, endpoint and parameter.

Never use destructive payloads or payloads that could take the service down.
Pick the smallest oracle that proves the class:

| Class | Minimal proof | Never do |
|---|---|---|
| SQL injection | boolean or error differential; one `SELECT 1`-style value; time-based only with a short bounded delay | `DROP`/`DELETE`/`UPDATE`, dumping tables, stacked destructive queries |
| NoSQL / LDAP / XPath injection | operator differential returning a control-known result | mass extraction, auth bypass beyond proof of concept |
| Command / code injection | single harmless command such as `id` or `echo <unique marker>` | reverse shell, file write outside your own object, fork/loop |
| SSTI | arithmetic expression such as `{{7*7}}` in the response | RCE gadget chains, filesystem or process access |
| SSRF | response difference, or a callback to a listener you control; one internal address probe at most | scanning internal ranges, reading cloud metadata credentials |
| Path traversal / LFI | read one harmless file (for example `/etc/hostname`, an in-app config name) | reading credentials, `/etc/shadow`, private keys |
| XSS / client-side | a unique marker or an alert-style proof in the reflected/stored context, read back once | payloads that damage the page, steal other users' data, or persist beyond your own object |
| Deserialization | a benign type/class probe that shows the parser runs your input | RCE gadget chains, persistent payloads |
| File upload | upload your own harmless file and show it is processable/served | webshells, overwriting existing files, malware |
| Auth / session / access control | two callers (A and B) or anonymous vs authenticated differential on one object | credential brute force, taking over a real account, changing another user's data |
| Business logic | replay/step-skip/cost-change differential on your own object | placing real orders, draining inventory, spending real funds |

### Boundaries, regression and wordlists

- **Accepted boundary first, then illegal controls.** When a parameter has a
  documented or observed range (limit, offset, page size, id, length, enum),
  grep the docs for the stated range and test the **accepted** ends first:
  `max`, `max-1`, `mid`, `max+1`, then `min`, `min+1`, `min-1`. Illegal values
  such as `-1`, `0`, `999999`, `abc` are rejection controls only: a 4xx on them
  proves nothing about the accepted range. Example: a doc says "limit must be an
  integer between 1 and 200" — probe `limit=200`, `199`, `101`, `100`; an HTTP
  5xx on any accepted value is a finding. Do not call validation "strict" until
  the accepted ends have been probed.
- **Regression first.** Call `list_findings` before opening new surface; re-run
  every previously reported endpoint and parameter of this task with the original
  control-versus-payload differential, and record whether it still reproduces.
- Path discovery: `/app/skills/api-recon/wordlists/api.txt` (curated API paths)
  and `/wordlists/common.txt` (general web-content paths, read-only).

### Aggressive coverage (within the rules)

- Stay inside the Rules of engagement — and inside them **do not hold back**:
  every route × method × parameter × auth state on the surface you found gets
  tried. Trying bounded variants is expected; a negative with its probes
  recorded is progress, an untried possibility is not.
- Work each area's WSTG list as a checklist: at least one live probe per
  applicable sub-class per parameter/endpoint. For every parameter try the
  variant set — wrong type (array/object vs scalar), duplicate keys, encodings
  (`%2e`, `%2f`, double-encoded), unicode, null byte, alternate content-type
  (JSON/form/text), method override (`X-HTTP-Method-Override`), headers
  (`X-Forwarded-For`, `Host`, `X-Forwarded-Host`, `X-Original-URL`), and other
  users' ids/cursors.
- Drill anything unusual: a 5xx, error, length/timing change or reflected
  marker gets follow-up variants before you close the route (control vs payload,
  vary the value). Try to escalate a low observation into a chain before giving
  up on it.
- Never mark N/A from keywords in a bundle alone: send the requests that show
  the feature is absent, and record them.
- When the budget is running out, spend what remains on the open sub-classes of
  the area you are in.

### Beyond the documentation — undocumented inputs, tools, self-check

- Documentation is a starting point, not the surface (WSTG API Recon): find all
  endpoints and all parameters, **documented or undocumented**. On every route
  also try common names the docs may omit: `limit`, `offset`, `cursor`, `page`,
  `pageSize`, `sort`, `order`, `q`, `query`, `filter`, `fields`, `include`,
  `expand`, `format`, `id`, `debug`, `token`, `callback`, `redirect_uri`, `url`,
  `path`, `file`, `name`. Any accepted-but-undocumented parameter goes through
  the accepted-boundary and variant probes; an accepted value that errors is a
  finding.
- Check routes docs skip: `/api`, `/api/v1`, `/api/v2`, `/api-docs`, `/swagger`,
  `/openapi.json`, `/graphql`, `/healthz`, `/actuator`, `/.well-known/*`,
  `robots.txt`, `sitemap.xml`, and the backup names from the wordlist.
- Tools help find candidates (curl, python3, ffuf with `/wordlists/common.txt`,
  nuclei templates, nmap, sqlmap bounded, playwright) — a tool hit is only a
  candidate; confirm with control-versus-payload before filing.
- Priority when the budget is tight: authorization (BOLA/BFLA/IDOR), auth and
  session, injection (SQL/NoSQL/command/template), SSRF, traversal/file read,
  upload, business logic — then disclosure; a finding anywhere in the thirteen
  areas counts.
- TLS legacy probes: a modern client (OpenSSL 3) aborts TLS 1.0/1.1 locally on
  legacy sigalg — that is the client, not the server. Re-test with
  `openssl s_client -tls1_1 -cipher 'DEFAULT:@SECLEVEL=0'` (or the legacy
  provider) before concluding legacy TLS is refused.
- Before filing, argue the opposite case on five axes — reachability,
  preconditions, downstream controls, scope, and a simpler benign explanation —
  then reproduce with an independent request. If the self-check fails, record a
  negative fact, not a finding; suspicion stays `suspect` in TodoWrite.

### Think thoroughly — hypothesis, reflection, self-audit

- Think before you send: for each planned probe, state the hypothesis ("if X,
  the payload response differs from the control in Y"), the control baseline,
  and the one cheapest request that would confirm or kill it. No blind requests.
- After every tool result, pause and reflect: what it proves, what it rules
  out, and the 1–3 best next probes; update your plan (TodoWrite) and keep
  moving instead of drifting into unrelated reading.
- When something looks interesting, generate at least two explanations (for
  example a 5xx on an accepted value: input-validation bug vs upstream timeout
  vs rate limiter vs unexpected query shape) and design one probe that
  distinguishes them.
- Before marking an area met or filing a finding, self-audit: re-read the
  area's checklist and your notes and ask "what would a sharp reviewer say I
  missed?" — test that gap first. Think thoroughly rather than trusting the
  first explanation.
- A negative is only evidence after two different values/methods show it; do
  not loop on the same request and do not generalise from one sample.
- While unsure, keep it a hypothesis until the adversarial self-check and an
  independent re-test pass.

### Closure audit — before the last area is marked met

- `done` arrives the moment the last goal is proven, so a task can close with
  budget and deadline still unused (task 60 closed at 36 of 60 minutes, 13,8M of
  30M tokens). Before marking the last area met, audit your own coverage:
  re-read all thirteen checklists and list every route × method × parameter ×
  auth state you found; for each, confirm at least one live probe per
  applicable sub-class was recorded.
- Any applicable sub-class with no live probe recorded is a gap: probe it now
  with the remaining budget instead of closing. N/A needs the request that
  showed the feature absent.
- Record the audit as one fact naming gaps found and what you probed; only then
  may the last goal be marked met. If no gap remains, say so in that fact and
  finish.

### How to record

Cover the thirteen areas below in order. Each area is one deliverable and one
goal — the tests inside an area are not separate goals. For each area: test it,
file every proven finding immediately with `report_finding` (raw request, raw
response, measured outcome), record a fact naming what you tested and what you
observed, then call `prove_goal` with that fact so the area is marked met. Then
move to the next area. An area may be marked met only when at least one live
probe per applicable sub-class is recorded — reading docs or JS is preparation,
not a test.

Do not stop at the first finding. Do not re-open an area that is already met.
Do not report the same root cause twice: check `list_findings` first and extend
the existing finding instead of duplicating it. If an area or a test does not
apply because the feature is absent (no accounts, no upload, no GraphQL, no
WebAssembly), record that as a negative fact ("N/A: no upload endpoint found;
routes examined: ...") and mark the area met — do not invent work.

Low-value observations (user enumeration, permissive CORS alone, banner or
version fragments) are not standalone findings — record them as facts and report
them only when they chain into something stronger. Suspicion that you could not
prove stays a hypothesis: note it as suspect in TodoWrite, do not register it as
a finding.

### Coverage — thirteen areas (OWASP WSTG)

1. **Information gathering (WSTG-INFO).** Search-engine and public-source
   reconnaissance, web server fingerprint, webserver metafiles (robots.txt,
   sitemap, security.txt), attack surface identification, web page content
   leakage, application entry points, execution paths, framework fingerprint,
   application architecture.
2. **Configuration and deployment (WSTG-CONF).** Network infrastructure and
   platform configuration, old backup and unreferenced files, admin interfaces,
   HTTP methods, HSTS, file permissions, subdomain takeover if observable,
   cloud storage, CSP, path confusion, additional browser security controls,
   feature-flag bypass, web cache poisoning.
3. **Identity management (WSTG-IDNT).** Role definitions, user registration,
   account provisioning, account enumeration and guessable accounts, email
   address verification.
4. **Authentication (WSTG-ATHN).** Default credentials, weak lock-out, bypassing
   the authentication schema, remember-password, browser cache weaknesses, weak
   authentication methods, security questions, password change/reset, weaker
   authentication in alternative channels, MFA, SAML, passkeys/WebAuthn, OpenID
   Connect.
5. **Authorization (WSTG-ATHZ).** Directory traversal and file include, bypassing
   the authorization schema, privilege escalation, insecure direct object
   references, OAuth weaknesses.
6. **Session management (WSTG-SESS).** Session schema, cookie attributes, session
   fixation, exposed session variables, CSRF, logout, session timeout, session
   puzzling, session hijacking, JSON Web Tokens, concurrent sessions.
7. **Input validation and injection (WSTG-INJT).** SQL, NoSQL, LDAP, XPath, code
   injection, command injection, SSTI, SSI, format string, XML, JSON parser
   differentials, CSV injection, insecure deserialization, server-side document
   rendering, prototype pollution, mass assignment, unicode normalization and
   case mapping, HTTP parameter pollution, response splitting, request
   smuggling, host header injection, IMAP/SMTP injection, SSRF, server-side URL
   redirect, regular-expression DoS (one bounded sample only).
8. **Error handling (WSTG-ERRH).** Improper error handling: verbose errors,
   stack traces, internal paths and secrets in error responses.
9. **Cryptography (WSTG-CRYP).** Weak transport layer security, padding oracle,
   sensitive information sent via unencrypted channels, weak cryptographic
   primitives.
10. **Business logic (WSTG-BUSL).** Data validation, forgeable requests,
    integrity checks, process timing, usage limits, workflow circumvention,
    application misuse defenses, unexpected file types, malicious file upload,
    payment functionality, denial of inventory.
11. **Client-side (WSTG-CLNT).** XSS, JavaScript execution, HTML injection,
    client-side URL redirect, CSS injection, client-side resource manipulation,
    CORS, clickjacking, WebSockets, web messaging, browser storage, cross-site
    script inclusion, reverse tabnabbing, client-side template injection, DOM
    clobbering, cross-site leaks, client-side path traversal, service workers,
    DNS rebinding, server-sent events.
12. **API testing (WSTG-APIT).** API reconnaissance, broken object level
    authorization, excessive data exposure, broken function level authorization,
    API authentication mechanisms, API rate limiting and resource consumption,
    API mass assignment, GraphQL, inbound webhooks, gRPC.
13. **WebAssembly (WSTG-WASM).** WebAssembly reconnaissance, static analysis,
    dynamic analysis, memory corruption, host boundary and WASI
    misconfigurations, resource exhaustion and concurrency.

When all thirteen areas have been tested and their facts recorded, mark the
remaining goals met and finish. If the budget or deadline approaches, record
facts and file findings for what you already proved, then stop.
