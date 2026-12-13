# Goal: all-rounder, satu task (template)

> **Jangan pakai template ini pada aset yang bukan milikmu.** Kalimat
> "the operator has authorized this assessment" adalah pernyataan operator,
> bukan verifikasi teknis; skrip hanya memeriksa allowlist.

## Why this template exists

Satu task dengan cakupan seluas mungkin, untuk aset yang memang milik operator
dan ingin dinilai menyeluruh dalam sekali jalan.

Tiga keputusan yang membuatnya produktif, bukan sekadar lama:

1. **Sepuluh area bernomor, masing-masing ditutup fact.** Planner memecah goal
   menjadi hipotesis; area bernomor memberi batas alami sehingga ia tidak
   membuka cabang tanpa akhir. Menutup tiap area dengan `record_fact` +
   `prove_goal` membuat progres terlihat walau status akhirnya `timeout`.
2. **Finding difile segera.** Run panjang selalu berakhir `timeout` (budget atau
   deadline), dan reporter tidak selalu sempat menutup. Yang menyelamatkan hasil
   adalah finding yang sudah tercatat saat terbukti.
3. **Kriteria berhenti eksplisit.** "Setelah sepuluh area tertutup, selesai" —
   tanpa itu planner terus menambah hipotesis sampai budget habis.

## Goal text

Assess {{TARGET}} only. The operator has authorized this assessment of their own
asset. All HTTP methods are permitted (GET, HEAD, POST, PUT, PATCH, DELETE,
OPTIONS). Hard limits: at most 2 requests per second, no DoS or flood, no
credential brute force, and never delete or modify a record you did not create.

Cover the ten areas below in order. For **each** area: test it, file every proven
finding immediately with the raw request and the raw response, record a fact
naming what you tested and what you observed, then call `prove_goal` with that
fact so the area is marked met. Then move to the next area. Do not stop early and
do not re-open an area that is already met.

1. **Surface map.** Document an OpenAPI/schema route if one exists, robots.txt,
   sitemap, JS bundles, source maps, and the full route list. Record which
   endpoints are anonymous.
2. **Input validation.** Malformed, missing, extra, wrong-typed, out-of-range,
   unicode and null-byte values on every parameter of every documented endpoint.
   A 5xx from user input is a finding; note which endpoints correctly return 4xx.
3. **Injection.** SQL (error/boolean/UNION), NoSQL, command, template (SSTI),
   LDAP, header and JSON-body injection. Prove with a control-versus-payload
   differential.
4. **Server-side fetch and files.** SSRF on every URL/callback parameter, path
   traversal and local file read on path/name/file parameters, and file-upload
   handling if an upload endpoint exists.
5. **Authentication and session.** Anonymous versus authenticated capability,
   session rotation and fixation, logout invalidation, CSRF tokens on
   state-changing requests, cookie flags, and whether any session value reaches
   JavaScript.
6. **Authorization and object references.** Compare caller A with caller B;
   enumerate ids, keys and slugs; test mass assignment and extra fields; test
   admin-only paths without the admin role.
7. **Client-side.** Reflected and stored XSS through every free-text field, read
   back through whichever endpoint returns it; check the bundle for HTML sinks.
8. **Disclosure and hardening.** Security headers and cookie flags per route
   class, secrets in bundles/config/source maps, exposed backups or dot files,
   verbose errors, reverse-proxy fingerprint.
9. **Business logic and abuse.** State changes that should need confirmation,
   replay/duplicate submission, pagination depth, cost-changing parameters, and
   rate limiting observed (not flooded).
10. **Protocol behaviour.** Method handling (OPTIONS/TRACE/unknown), CORS
    preflight, HTTP version behaviour, redirect chains, and cache headers.

When all ten areas have been tested and their facts recorded, mark the remaining
goals met and finish. If the budget or deadline approaches, record facts and file
findings for what you already proved, then stop.
