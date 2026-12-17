# Comprehensive assessment goal (template)

Placeholders: `{{TARGET}}` is replaced by the runner. Everything else is fixed text.

## Why the goal is shaped this way

1. **Finite areas, each closed by a recorded fact.** In this deployment a finding
   cannot close a goal: `prove_goal` requires a verified traffic binding
   (`agent/tools.go:1722-1734`), the traffic store only holds panel captures, and
   `WebFetch` is blocked by the sandbox policy (`egress denied: IP 127.0.0.1`).
   Goals therefore close on **facts**, which is how task 14 reached `done`.
   Without the "record a fact per area" rule the task always ends `timeout` with
   every goal still open.
2. **Coverage is enumerated** so the planner does not spend the whole budget on
   one class (measured: a single "test everything" goal exhausted 8M tokens with
   12 goals still open).
3. **Method allowance is explicit.** A read-only goal structurally excludes
   access control, mass assignment and CSRF; those need two sessions and writes.
4. **Evidence requirement is per finding**, not per task, so a partial run still
   produces usable results.
5. **Ownership is stated once, as the operator's authorization.** Do not reuse
   this template against an asset the operator does not own.

> **Jangan pakai template ini pada aset yang bukan milikmu.** Kalimat
> "the operator has authorized this assessment" adalah pernyataan operator,
> bukan verifikasi teknis; skrip hanya memeriksa allowlist.

## Goal text

Assess {{TARGET}} only. The operator has authorized this assessment of their own
asset. All HTTP methods are permitted (GET, HEAD, POST, PUT, PATCH, DELETE,
OPTIONS).

Cover these areas in order. For each area: test it, file every proven finding
immediately with the raw request and the raw response, then record a fact naming
what you tested and what you observed, and mark that area's goal met. Do not
defer reporting or fact recording to the end.

1. **Input validation and unhandled exceptions.** For every documented endpoint,
   send malformed, missing, extra, wrong-typed, out-of-range, unicode and
   null-byte values in query parameters and JSON bodies. A 5xx produced by
   user-controlled input is a finding even when the body is generic. Note the
   endpoints that correctly return 4xx for the same class of mistake. For any
   documented range (e.g. `limit` 1..200), test both accepted ends too:
   `min-1, min, min+1, max-1, max, max+1` — a rejected value proves only
   validation; an accepted value that errors (5xx) is a finding. Before opening
   a new area, check `list_findings` and re-test any previously reported endpoint
   with the original differential. Path wordlist: `/wordlists/common.txt`.
2. **Injection and server-side fetch.** SQL (error, boolean, UNION, and
   time-based only where it cannot affect availability), NoSQL, command,
   template (SSTI), header injection and JSON-body injection on every parameter
   of every endpoint. Also SSRF and path traversal / local file read on any
   parameter that accepts a URL, path, name or file. Prove each with the
   differential response (control versus payload).
3. **Authentication and session.** Establish what an anonymous caller can do.
   Test login and registration with a throwaway account you create, session
   rotation and fixation, whether logout invalidates the session, CSRF token
   enforcement on state-changing requests, cookie flags (HttpOnly, Secure,
   SameSite), and whether any session value is exposed to JavaScript.
4. **Authorization and object-level access.** Compare what caller A receives
   with caller B for the same request. Enumerate ids, keys, slugs and numeric
   references. Test state-changing endpoints directly: create, update, cancel and
   any admin-only path.
5. **Stored and reflected XSS.** Submit HTML and JavaScript payloads to every
   free-text field, then read the value back through whichever endpoint returns
   it. Check the client bundle for HTML sinks that would execute it.
6. **Information disclosure and hardening.** Security headers and cookie flags
   per route class (document, API 2xx, API 4xx, static asset); exposed secrets in
   bundles, source maps, config routes, .git, backups and dot files; verbose
   errors or stack traces; directory listing; what the reverse proxy reveals.
7. **Abuse and business logic.** State changes that should require confirmation,
   replay or duplicate submissions, identifier depth on pagination cursors,
   limits and offsets, and any parameter that changes cost or side effects.
   Observe rate limiting without flooding.

Hard limits: at most 2 requests per second, no DoS or flood, no credential brute
force, and never delete or modify a record you did not create.

When every area above has been tested and its fact recorded, mark the remaining
goals met and finish. If the budget or the deadline approaches, record facts and
file findings for what you already proved before it ends.
