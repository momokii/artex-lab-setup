# Goal: authentication, authorization and object references

## Why this template exists

Kelas yang mustahil diuji dengan GET saja: butuh dua sesi dan request yang mengubah state. Dipakai untuk aplikasi yang punya akun, peran, atau objek ber-id.

> **Jangan pakai template ini pada aset yang bukan milikmu.** Kalimat
> "the operator has authorized this assessment" adalah pernyataan operator,
> bukan verifikasi teknis; skrip hanya memeriksa allowlist.

## Goal text

Assess {{TARGET}} only. The operator has authorized this assessment of their own asset. All HTTP methods are permitted (GET, HEAD, POST, PUT, PATCH, DELETE, OPTIONS). Hard limits: at most 2 requests per second, no DoS or flood, no credential brute force, and never delete or modify a record you did not create. File each finding the moment it is proven, with the raw request and the raw response.
Establish what an anonymous caller can do. Then create a throwaway account and compare what caller A receives with caller B for the same request. Enumerate ids, keys and slugs. Test state-changing endpoints directly, but only against records you created in this run: create, update, cancel and move your own object, and try an admin-only path without the admin role. Do not modify or cancel anything that existed before you started. Test CSRF on state-changing requests and whether a session value is exposed to JavaScript. Report only what the responses prove, and stop once each authorization question has an answer.
