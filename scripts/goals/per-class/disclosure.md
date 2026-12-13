# Goal: information disclosure and hardening

## Why this template exists

Kelas termurah dan paling cepat: tidak butuh state, dan hasilnya mudah diverifikasi ulang oleh operator (header, file, bundle).

> **Jangan pakai template ini pada aset yang bukan milikmu.** Kalimat
> "the operator has authorized this assessment" adalah pernyataan operator,
> bukan verifikasi teknis; skrip hanya memeriksa allowlist.

## Goal text

Assess {{TARGET}} only. The operator has authorized this assessment of their own asset. All HTTP methods are permitted (GET, HEAD, POST, PUT, PATCH, DELETE, OPTIONS). Hard limits: at most 2 requests per second, no DoS or flood, no credential brute force, and never delete or modify a record you did not create. File each finding the moment it is proven, with the raw request and the raw response.
Check security headers and cookie flags per route class (document, API 2xx, API 4xx, static asset); exposed secrets in JavaScript bundles, source maps, config routes, .git, backup and dot files; verbose errors or stack traces; directory listing; and what the reverse proxy reveals about the origin. Cite the exact header set or file content that proves each finding, and stop once the matrix is complete.
