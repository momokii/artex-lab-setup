# Wordlists mounted into the panel

`common.txt` — web-content path list, mounted read-only at `/wordlists/common.txt`
in the `artex` container by `docker-compose.lab.yml`.

- Source: https://github.com/danielmiessler/SecLists `Discovery/Web-Content/common.txt`
  at commit `057ec4cb6694a586a219787b97ad04b1507893f0` (accessed 2026-12-16)
- Licence: MIT (Copyright (c) 2018 Daniel Miessler)
- Size: 4,751 entries

Use it with `ffuf`, e.g. `ffuf -w /wordlists/common.txt -u https://<target>/FUZZ`.
The curated API path list ships in the image at
`/app/skills/api-recon/wordlists/api.txt` (126 entries).

Not bundled: `jwt_tool` is GPL-3.0 and needs extra Python packages; JWT probes
are done with the Python standard library (`python3` is in the image).
