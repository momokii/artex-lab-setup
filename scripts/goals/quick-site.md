# Goal: quick site — small or static target (template)

> **Jangan pakai template ini pada aset yang bukan milikmu.** Kalimat
> "the operator has authorized this assessment" adalah pernyataan operator,
> bukan verifikasi teknis; skrip hanya memeriksa allowlist.

## Why this template exists

Measured waste: an all-rounder run against a static portfolio site (task 35)
spent **16.6M input tokens and $0.69** on ten areas, and the four areas that
cannot apply (auth, authorization, business logic, client-side sinks) produced
nothing. A 24 MB/2 h run on a site with no accounts is not thorough, it is
expensive.

This template covers the four areas that can actually yield something on a site
without authentication, and stops. Expect roughly a quarter of the cost.

## Goal text

Assess {{TARGET}} only. The operator has authorized this assessment of their own
asset. All HTTP methods are permitted (GET, HEAD, POST, PUT, PATCH, DELETE,
OPTIONS). Hard limits: at most 2 requests per second, no DoS or flood, no
credential brute force, and never delete or modify a record you did not create.

Cover these four areas in order. For each: test it, file every proven finding
immediately with the raw request and the raw response, record a fact naming what
you tested and what you observed, then call `prove_goal` with that fact so the
area is marked met. Then move on. Do not stop early and do not re-open a met area.

1. **Surface and disclosure.** Route list (from the HTML, JS bundles, sitemap,
   robots.txt and any schema), security headers and cookie flags per route class,
   secrets in bundles or source maps, exposed config or backup files, verbose
   errors, reverse-proxy fingerprint.
2. **Input validation.** Malformed, missing, extra, wrong-typed, out-of-range,
   unicode and null-byte values on every parameter of every endpoint you found. A
   5xx produced by user-controlled input is a finding; note which endpoints return
   a clean 4xx for the same mistake. For any documented range (e.g. `limit`
   1..200) test the accepted ends too: `min-1, min, min+1, max-1, max, max+1` —
   an accepted value that errors is a finding.
3. **Injection and server-side fetch.** SQL, NoSQL, command, template and header
   injection wherever a parameter reaches the server; SSRF and path traversal on
   any URL, path or file parameter. Prove with a control-versus-payload
   differential.
4. **Protocol behaviour.** Method handling (OPTIONS, TRACE, unknown methods), CORS
   preflight, redirects and scheme downgrades, cache headers, HTTP version
   behaviour.

Skip authentication, authorization, business-logic and client-side-XSS areas unless
you find concrete evidence during the four above that the site has accounts, forms
or stored content — in that case record a fact and note it for the operator instead
of opening a new line of work.

When the four areas are tested and their facts recorded, mark the goals met and
finish.
