# Goal: input validation and unhandled exceptions

## Why this template exists

Satu kelas saja supaya goal berhingga dan task cepat selesai. Dipakai ketika target punya banyak endpoint berparameter; hasilnya paling sering berupa 5xx dari input pengguna.

> **Jangan pakai template ini pada aset yang bukan milikmu.** Kalimat
> "the operator has authorized this assessment" adalah pernyataan operator,
> bukan verifikasi teknis; skrip hanya memeriksa allowlist.

## Goal text

Assess {{TARGET}} only. The operator has authorized this assessment of their own asset. All HTTP methods are permitted (GET, HEAD, POST, PUT, PATCH, DELETE, OPTIONS). Hard limits: at most 2 requests per second, no DoS or flood, no credential brute force, and never delete or modify a record you did not create. File each finding the moment it is proven, with the raw request and the raw response.
For every documented endpoint, send malformed, missing, extra, wrong-typed, out-of-range, unicode and null-byte values in query parameters and JSON bodies. A 5xx produced by user-controlled input IS a finding (improper input validation / unhandled exception) — file it even when the body is generic. Record which endpoints correctly return 4xx for the same class of mistake, as the control. For every parameter with a documented or observed range (limit, offset, page size, id, length), read the stated range and probe `min-1, min, min+1, max-1, max, max+1` — the largest accepted value included; a rejected 4xx proves only validation, an accepted value that errors (5xx) is a finding. Stop once every endpoint has been covered once.
