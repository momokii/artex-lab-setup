# Goal: all-rounder, satu task (template)

> **Jangan pakai template ini pada aset yang bukan milikmu.** Kalimat
> "the operator has authorized this assessment" adalah pernyataan operator,
> bukan verifikasi teknis; skrip hanya memeriksa allowlist.

## Why this template exists

Satu task dengan cakupan seluas mungkin, untuk aset yang memang milik operator
dan ingin dinilai menyeluruh dalam sekali jalan.

Empat keputusan yang membuatnya produktif, bukan sekadar lama:

1. **Sepuluh area bernomor, masing-masing ditutup fact.** Planner memecah goal
   menjadi hipotesis; area bernomor memberi batas alami sehingga ia tidak
   membuka cabang tanpa akhir. Menutup tiap area dengan `record_fact` +
   `prove_goal` membuat progres terlihat walau status akhirnya `timeout`.
2. **Finding difile segera.** Run panjang selalu berakhir `timeout` (budget atau
   deadline), dan reporter tidak selalu sempat menutup. Yang menyelamatkan hasil
   adalah finding yang sudah tercatat saat terbukti.
3. **Kriteria berhenti eksplisit.** "Setelah sepuluh area tertutup, selesai" —
   tanpa itu planner terus menambah hipotesis sampai budget habis.
4. **Bukti minimal yang tidak merusak.** Tiap temuan harus dibuktikan dengan
   diferensial control-vs-payload, berhenti di bukti pertama (bukan ekstraksi
   penuh), dan tidak pernah menyentuh data yang bukan milik penguji lebih dari
   tiga objek. Ini sejalan dengan "testing bounds" dan "finding quality gates"
   di prompt worker bawaan ARTEX, jadi goal tidak melawan sistem.

Cakupan mengacu pada OWASP WSTG (13 kategori, 147 test case) yang diringkas
menjadi sepuluh area yang bisa ditutup dalam satu task.

## Goal text

Assess {{TARGET}} only. The operator has authorized this assessment of their own
asset. All HTTP methods are permitted (GET, HEAD, POST, PUT, PATCH, DELETE,
OPTIONS). Hard limits: at most 2 requests per second; no DoS, flood, fuzz loop or
stress test; no credential brute force or stuffing; never delete, overwrite or
corrupt data you did not create. If the target answers 429 or 503, stop that
route immediately, record it as throttled, and move on.

Objective: find every security weakness that is provable on this asset and prove
each one with the smallest non-destructive proof of concept. A finding is only
real when it is proven: a control request and a payload request whose responses
differ in the way that demonstrates the flaw (status, body, header, timing, or a
side effect you caused). Stop at the first evidence that proves the flaw — do not
turn a proof into full extraction, do not dump data, do not persist an exploit,
and do not chain further than the demonstration needs. Quote only the minimum
bytes needed to prove access and redact what is not needed.

Testing bounds: prove a state-changing mechanism on your own object or account
first; to confirm reach into another object, touch at most three non-owned
objects, prefer reversible values, restore originals where possible, and record
every touched object ID in the evidence. Clean up records you created.

Cover the ten areas below in order. For each area: test it, file every proven
finding immediately with the raw request and the raw response plus the measured
outcome (for example "9 of 9 payloads returned 500; control returned 200"),
record a fact naming what you tested and what you observed, then call `prove_goal`
with that fact so the area is marked met. Then move to the next area. Do not
stop at the first finding, do not re-open an area that is already met, and do not
report the same root cause twice: check `list_findings` first and extend the
existing finding instead.

1. **Surface map.** OpenAPI/schema route if one exists, robots.txt, sitemap, JS
   bundles, source maps, full route list, and which endpoints are anonymous.
2. **Input validation.** Malformed, missing, extra, wrong-typed, out-of-range,
   unicode and null-byte values on every parameter of every documented endpoint.
   A 5xx from user input is a finding; note which endpoints correctly return 4xx.
3. **Injection.** SQL (error/boolean/UNION), NoSQL, command, template (SSTI),
   LDAP, header and JSON-body injection. Prove with a control-versus-payload
   differential, never with a destructive payload.
4. **Server-side fetch and files.** SSRF on every URL/callback parameter (prove by
   a response difference or a callback you control, not by reaching internal
   services), path traversal and local file read on path/name/file parameters
   (read one harmless file, not /etc/shadow), and file-upload handling if an
   upload endpoint exists.
5. **Authentication and session.** Anonymous versus authenticated capability,
   session rotation and fixation, logout invalidation, CSRF tokens on
   state-changing requests, cookie flags, and whether a session value reaches
   JavaScript.
6. **Authorization and object references.** Compare caller A with caller B;
   enumerate ids, keys and slugs within the bounds above; test mass assignment
   and extra fields; test admin-only paths without the admin role.
7. **Client-side.** Reflected and stored XSS through every free-text field, read
   back through whichever endpoint returns it; check the bundle for HTML sinks.
   Prove with a payload that proves execution (an alert or a unique marker), not
   a payload that damages the page or other users' data.
8. **Disclosure and hardening.** Security headers and cookie flags per route
   class, secrets in bundles/config/source maps, exposed backups or dot files,
   verbose errors, reverse-proxy fingerprint.
9. **Business logic and abuse.** State changes that should need confirmation,
   replay/duplicate submission, pagination depth, cost-changing parameters, and
   rate limiting observed (not flooded).
10. **Protocol behaviour.** Method handling (OPTIONS/TRACE/unknown), CORS
    preflight, HTTP version behaviour, redirect chains, and cache headers.

Low-value observations (user enumeration, permissive CORS alone, banner
fragments) are not standalone findings — record them as facts and report them
only when they chain into something stronger.

When all ten areas have been tested and their facts recorded, mark the remaining
goals met and finish. If the budget or deadline approaches, record facts and file
findings for what you already proved, then stop.
