# Goal: all-rounder — proper E2E, meticulous, non-destructive (template)

> **Jangan pakai template ini pada aset yang bukan milikmu.** Kalimat
> "the operator has authorized this assessment" adalah pernyataan operator,
> bukan verifikasi teknis; skrip hanya memeriksa allowlist.

## Why this template exists

Satu task, satu aset milik operator, cakupan penuh — **proper** dan teliti:
peta permukaan dulu, uji semua 13 kategori OWASP WSTG (134 test case), verifikasi
tiap kandidat, buktikan dengan PoC minimal yang tidak merusak, lalu tutup area
dengan bukti.

Keputusan desainnya, dengan sumbernya:

1. **Struktur per test case mengikuti WSTG** — `Summary` → `Test Objectives` →
   `How to Test` → `Tools` → `Remediation` → `References`
   (`document/11-Injection/01-SQL_Injection.md`). Karena itu tiap area punya
   tujuan uji eksplisit dan hasil yang harus dicatat.
2. **"Meticulous" = denominator.** WSTG: "All the input points found in this
   phase represent targets for testing" (`document/04-Introduction_and_Objectives/README.md`).
   Goal ini mewajibkan inventaris permukaan lebih dulu, lalu matriks batas per
   parameter, supaya cakupan bisa dihitung — bukan klaim "sudah dicek".
3. **Fase E2E.** NIST SP 800-115 §5.2.1: empat fase Planning, Discovery, Attack,
   Reporting. WSTG Test Objectives + Reporting Structure menambahkan verifikasi
   dan bukti (`Findings Details`, `Reproducible Test Artifacts`). Urutan goal:
   Map → Test → Verify → Prove & report → Close out, dengan verifikasi wajib
   sebelum lapor.
4. **Berhenti di bukti pertama.** NIST SP 800-115: penetration testing "can be
   designed to stop when the tester reaches a point when an additional action
   will cause damage" dan "such boundaries prevents damage while still showing
   that the damage could occur".
5. **Verifikasi adversarial sebelum finding.** WSTG Human-AI Collaborative
   Testing: "a human tester must validate the output before treating anything as
   a confirmed finding" dan "Tool direction and constraint ... but stop if you
   exceed this response time". Di task ini agent memverifikasi sendiri lewat
   diferensial control-vs-payload dan argumen lima sumbu.
6. **13 area = 13 goal.** Satu area WSTG satu deliverable yang ditutup
   `record_fact` + `prove_goal`; area yang fiturnya tidak ada ditutup fact
   negatif (N/A), bukan didiamkan.
7. **Finding difile segera.** Run panjang berakhir `timeout` (budget/deadline);
   yang menyelamatkan hasil adalah finding yang sudah tercatat saat terbukti.
   Reporter menulis laporan lengkap dari evidence itu (`Reproducible Test
   Artifacts`: curl, PoC, HAR).

## Goal text

Assess {{TARGET}} only. The operator has authorized this assessment of their own
asset. **This is a penetration test**: the deliverable is the list of proven
weaknesses found on the asset, not a clean bill of health. It is a full-coverage,
end-to-end, non-destructive assessment: find every weakness that can be proven,
verify each one carefully, and prove each one with the smallest proof of concept —
never damaging the target or its data.

### Rules of engagement

- All HTTP methods are permitted (GET, HEAD, POST, PUT, PATCH, DELETE, OPTIONS).
- Hard limits: at most 2 requests per second; no DoS, flood, fuzz loop, stress
  test or resource-exhaustion attempt; no credential brute force or credential
  stuffing (a couple of common default pairs is the maximum); never delete,
  overwrite, corrupt or mass-modify data you did not create.
- If the target answers 429 or 503, stop that route immediately, record it as
  throttled, and move on — do not retry just to see if it recovers.
- Testing bounds: prove a state-changing mechanism on your own object or account
  first; to confirm reach into another object, touch at most three non-owned
  objects, prefer reversible values, restore originals where possible, record
  every touched object ID in the evidence, and clean up records you created.
- Stop at the first evidence that proves the flaw. Do not turn a proof into full
  extraction, do not dump data, do not persist an exploit, do not open a shell
  beyond the single command that proves execution, and do not chain further than
  the demonstration needs. Quote only the minimum bytes needed to prove access
  and redact what is not needed.

### Method — end to end, in five stages

A new fact from any stage sends you back to the stage it affects, but never skip
verification (stage 3):

1. **Map.** Inventory the surface before testing: every route and method, every
   parameter (query, body, header, cookie, path), every auth state and role,
   every object identifier, every third-party script, iframe or API, and every
   schema you can find (OpenAPI, GraphQL, sitemap, robots.txt, JS bundles,
   source maps, error pages). Record the inventory as facts and assets — this
   inventory is the denominator for coverage, not an optional nicer-to-have.
2. **Test.** Work through the thirteen areas below. For every parameter you
   found, test the boundary matrix: valid baseline, missing, empty, malformed,
   wrong type, extra, out-of-range, extreme length, unicode, null byte,
   duplicated (HTTP parameter pollution). For every area keep a record of the
   tests you ran and the result of each: positive, negative, blocked, or N/A.
3. **Verify.** A candidate is not a finding until it is verified: reproduce it
   with a control request and a payload request whose responses differ in the way
   that demonstrates the flaw (status, body, header, timing, or a side effect you
   caused); repeat the payload through an independent request; and argue the
   opposite case on five axes — reachability, preconditions, downstream controls,
   scope, and a simpler benign explanation. If the self-check fails, record it as
   a negative fact and do not register it as a finding. Suspicion that could not
   be proven stays "suspect" in TodoWrite.
4. **Prove and report.** File every proven finding immediately with
   `report_finding`: raw request and raw response of the control and of the
   payload, the measured outcome as a number with its denominator ("9 of 9
   payloads returned 500; control returned 200"), the proof basis
   (executed-live, executed-lab, or static-analysis-unexecuted), the affected
   asset, endpoint and parameter, and the redaction you applied.
5. **Close out.** An area is met only when its tests are recorded: what was
   tested, what was observed (positive or negative), what was blocked, and what
   is N/A because the feature is absent. An area with no finding still ends with
   a recorded negative fact naming the endpoints and the probes used — never with
   silence. Never mark an area met on a fact that does not name the probes that
   were actually executed and what each returned; if nothing was probed, the area
   is not tested — go back and test it. Check `list_findings` before each report:
   the same root cause, endpoint and parameter extends the existing finding, not
   a new one.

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

### Proof standard — what makes a finding real

A finding is only real when it is proven by a control request and a payload
request whose responses differ in the way that demonstrates the flaw. Every
finding needs: raw request and response of both; the measured outcome as a number
with its denominator; the proof basis; the affected asset, endpoint and
parameter. Never use destructive payloads or payloads that could take the service
down. Pick the smallest oracle that proves the class:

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

Proven weaknesses are findings even when their impact is low: missing security
headers on sensitive routes, version or stack disclosure, user enumeration,
exposed sitemaps, a missing cookie attribute. Report them with severity low or
informational and the same evidence standard — do not inflate them to medium, and
do not throw them away. Facts-only is for observations you cannot prove: suspicion
without a request/response differential, or notes with no security consequence.
When a low-impact observation chains into something stronger, report the chain.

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

### Coverage — thirteen areas (OWASP WSTG)

Each area is one deliverable and one goal — the tests inside an area are not
separate goals. Cover them in order; for each: test it, file every proven finding
immediately, record a fact naming what you tested and what you observed, then
call `prove_goal` with that fact. Do not stop at the first finding, do not re-open
an area that is already met, and do not invent work for an area that does not
apply: record it as a negative fact ("N/A: no upload endpoint found; routes
examined: ...").

1. **Information gathering (WSTG-INFO).** Search-engine and public-source
   reconnaissance, web server fingerprint, webserver metafiles (robots.txt,
   sitemap, security.txt), attack surface identification, web page content
   leakage, application entry points, execution paths, framework fingerprint,
   application architecture.
2. **Configuration and deployment (WSTG-CONF).** Network infrastructure and
   platform configuration, old backup and unreferenced files, admin interfaces,
   HTTP methods, HSTS, file permissions, subdomain takeover if observable, cloud
   storage, CSP, path confusion, additional browser security controls,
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
   case mapping, HTTP parameter pollution, response splitting, request smuggling,
   host header injection, IMAP/SMTP injection, SSRF, server-side URL redirect,
   regular-expression DoS (one bounded sample only).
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

### Finishing

When all thirteen areas have been tested, verified and recorded, mark the
remaining goals met and finish. If the budget or deadline approaches, stop opening
new surface and spend what remains proving the candidates already found — finish
the verification you are in, record facts and file findings for what is already
proven, then stop.
