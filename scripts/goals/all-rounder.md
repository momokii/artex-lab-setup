# Goal: all-rounder — proper, WSTG-aligned (template)

> **Jangan pakai template ini pada aset yang bukan milikmu.** Kalimat
> "the operator has authorized this assessment" adalah pernyataan operator,
> bukan verifikasi teknis; skrip hanya memeriksa allowlist.

## Why this template exists

Satu task, satu aset milik operator, cakupan seluas mungkin — **proper**, bukan
diringkas. Cakupan mengikuti seluruh 13 kategori OWASP Web Security Testing
Guide (134 test case bernomor, WSTG-INFO sampai WSTG-WASM), dan setiap area
ditutup dengan bukti yang tercatat.

Keputusan desainnya:

1. **13 area = 13 goal.** Satu area WSTG menjadi satu deliverable yang ditutup
   `record_fact` + `prove_goal`. Area yang fiturnya tidak ada di target tetap
   ditutup dengan fact negatif (N/A), bukan dilewati.
2. **Finding difile segera.** Run panjang berakhir `timeout` (budget/deadline);
   yang menyelamatkan hasil adalah finding yang sudah tercatat saat terbukti.
3. **Bukti minimal yang tidak merusak.** Tiap temuan dibuktikan diferensial
   control-vs-payload, berhenti di bukti pertama, tanpa ekstraksi penuh, tanpa
   menyentuh data asing lebih dari tiga objek. Sejalan dengan "testing bounds"
   dan "finding quality gates" di prompt worker bawaan ARTEX.
4. **Kriteria berhenti eksplisit.** Semua area tertutup → selesai; budget atau
   deadline mendekat → rekam yang sudah terbukti lalu berhenti.
5. **Bukan checklist kosong.** Test case WSTG adalah peta, bukan kewajiban:
   yang tidak berlaku dicatat N/A dengan bukti singkat; yang berlaku diuji
   sampai ada bukti atau satu siklus negatif.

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

### How to record

Cover the thirteen areas below in order. Each area is one deliverable and one
goal — the tests inside an area are not separate goals. For each area: test it,
file every proven finding immediately with `report_finding` (raw request, raw
response, measured outcome), record a fact naming what you tested and what you
observed, then call `prove_goal` with that fact so the area is marked met. Then
move to the next area.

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
