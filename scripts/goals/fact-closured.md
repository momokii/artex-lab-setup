# Fact-closured goal (template)

Placeholders: `{{TARGET}}`. Used with `--goal-file`.

## Why this template exists

In this deployment a **finding cannot close a goal**: `prove_goal` requires a
verified traffic binding (`agent/tools.go:1723`), the traffic store only holds
panel captures, and the sandbox blocks the capture path. The settle sequence
defaults to `timeout` and only flips to `done` when `met` is true
(`server/engine_timeout.go:282-285`).

A **fact** has no such requirement, so goals are worded to be closed by facts.
This is the only path that reached `done` in this lab (task 14: 7 goals, all
proven by facts).

Two operational rules that make it actually happen:

1. **Prove explicitly.** Recording a fact is not enough; the agent must call
   `prove_goal` with the goal id and the fact id.
2. **Do not hit the hard budget ceiling.** When the ceiling is crossed the final
   planner round is skipped (`lifetime spend exceeded hard ceiling`), and that is
   the round where wrap-up proves goals from existing facts. Leave headroom.

> **Jangan pakai template ini pada aset yang bukan milikmu.** Kalimat
> "the operator has authorized this assessment" adalah pernyataan operator,
> bukan verifikasi teknis; skrip hanya memeriksa allowlist.

## Goal text

Assess {{TARGET}} only. The operator has authorized this assessment of their own
asset. All HTTP methods are permitted (GET, HEAD, POST, PUT, PATCH, DELETE,
OPTIONS). At most 2 requests per second, no DoS or flood, no credential brute
force, and never delete or modify a record you did not create.

Work through the areas below in order. For **each** area do all three steps and
only then move on:

1. Test the area.
2. Call `record_fact` with a precise observation (endpoint, request, observed
   status and the key response detail). File any proven vulnerability with
   `report_finding` and its raw request/response.
3. Call `prove_goal` with that area's goal id and the id of the fact you just
   recorded, so the goal is marked met.

Areas:

1. **Input validation and unhandled exceptions.** Send malformed, missing,
   extra, wrong-typed, out-of-range, unicode and null-byte values to the query
   parameters and JSON bodies of the documented endpoints. A 5xx produced by
   user-controlled input is a finding. Record which endpoints return a clean 4xx
   for the same mistake.
2. **Injection and server-side fetch.** SQL (error/boolean/UNION), NoSQL,
   command, template, header and body injection on every parameter; SSRF and path
   traversal on any URL, path, name or file parameter. Prove with a control
   versus payload differential.
3. **Authentication, authorization and object references.** Anonymous versus
   authenticated capability, session rotation, CSRF on state-changing requests,
   and whether object ids/keys/slugs can be swapped across callers.
4. **Disclosure and hardening.** Security headers and cookie flags per route
   class, secrets or source maps in bundles, exposed config/backup/dot files,
   verbose errors, reverse-proxy fingerprint.

Do not open new lines of work beyond these four areas. When all four goals are
met, finish. If the budget approaches its limit, record facts and call
`prove_goal` for the areas you already covered, then stop.
