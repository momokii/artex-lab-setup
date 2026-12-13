# Goal: injection and server-side fetch

## Why this template exists

Kelas kedua yang paling sering menghasilkan temuan nyata. Memisahkannya dari kelas lain mencegah planner menghabiskan seluruh budget di satu endpoint.

> **Jangan pakai template ini pada aset yang bukan milikmu.** Kalimat
> "the operator has authorized this assessment" adalah pernyataan operator,
> bukan verifikasi teknis; skrip hanya memeriksa allowlist.

## Goal text

Assess {{TARGET}} only. The operator has authorized this assessment of their own asset. All HTTP methods are permitted (GET, HEAD, POST, PUT, PATCH, DELETE, OPTIONS). Hard limits: at most 2 requests per second, no DoS or flood, no credential brute force, and never delete or modify a record you did not create. File each finding the moment it is proven, with the raw request and the raw response.
Test SQL (error, boolean, UNION, and time-based only where it cannot affect availability), NoSQL, command, template (SSTI), header and JSON-body injection on every parameter of every documented endpoint. Also test SSRF and path traversal / local file read on any parameter that accepts a URL, path, name or file. Prove each with a control-versus-payload differential, and stop when each sub-class has been tested on the endpoints that accept that kind of input.
