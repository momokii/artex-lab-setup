#!/usr/bin/env bash
# Run a coverage suite: one ARTEX task per attack class, each with a finite goal.
#
# Why per-class tasks: a single "test everything" goal makes the planner open
# hypotheses faster than the budget allows them to close, so the run always ends
# in ARTEX's "timeout" state (force-settled with goals still open). A finite goal
# converges and reaches "done", and each class gets its own report and evidence.
#
# Usage:
#   ./scripts/artex-suite.sh --target https://example.test --allow-host example.test \
#       --suite app --out DIR
#
# The suite name selects the class list; add your own in SUITES below.
set -euo pipefail
# shellcheck source=lib/compose.sh
. "$(dirname "${BASH_SOURCE[0]}")/lib/compose.sh"

TARGET=""
ALLOW_HOST=""
SUITE=""
TIMEOUT=1200
while [ $# -gt 0 ]; do
  case "$1" in
    --target) TARGET="${2:?--target needs a URL}"; shift 2 ;;
    --allow-host) ALLOW_HOST="${2:?--allow-host needs a host}"; shift 2 ;;
    --suite) SUITE="${2:?--suite needs a name}"; shift 2 ;;
    --timeout) TIMEOUT="${2:?--timeout needs seconds}"; shift 2 ;;
    -h|--help) sed -n '2,14p' "$0"; exit 0 ;;
    *) die "unknown argument: $1" ;;
  esac
done
[ -n "$TARGET" ] || die "FAIL: --target is required"
[ -n "$SUITE" ] || die "FAIL: --suite is required (web-api|next-app)"

# Class lists. Every goal is finite: it ends when that one class has been tested,
# and every goal says to file findings immediately so a partial run still counts.
case "$SUITE" in
  web-api)
    CLASSES=(
      "input-validation"
      "injection"
      "access-control"
      "disclosure"
    )
    ;;
  next-app)
    CLASSES=(
      "input-validation"
      "auth-session"
      "injection"
      "disclosure"
    )
    ;;
  *) die "FAIL: unknown --suite '$SUITE' (web-api|next-app)" ;;
esac

goal_for() {
  local cls="$1"
  local base="Assess $TARGET ONLY. Owner-authorized: this is the owner's own application, so ALL HTTP methods are allowed (GET, HEAD, POST, PUT, PATCH, DELETE, OPTIONS). File each finding the moment it is proven, with the raw request and raw response, and do not defer reporting. Hard limits: at most 2 requests per second, no DoS or flood, no credential brute force, never delete or modify a record you did not create. THIS TASK COVERS ONE CLASS ONLY — when it is tested, stop and report."
  case "$cls" in
    input-validation)
      printf '%s' "$base One class: INPUT VALIDATION AND UNHANDLED EXCEPTIONS. For every documented endpoint, send malformed, missing, extra, wrong-typed, out-of-range, unicode and null-byte values (query parameters and JSON bodies alike). A 5xx produced by user-controlled input IS a finding (improper input validation / unhandled exception): file it with the triggering request and the response, even when the body is generic. Compare endpoints that return a clean 4xx for the same class of mistake. Stop after every endpoint has been covered once." ;;
    injection)
      printf '%s' "$base One class: INJECTION AND SERVER-SIDE FETCH. SQL (error, boolean, UNION, time-based where safe), NoSQL, command, template (SSTI), LDAP, header and JSON-body injection on every parameter of every documented endpoint. Also SSRF and path traversal / local file read on any parameter that accepts a URL, path, name or file. Prove each with the differential response (control vs payload), and stop when each sub-class has been tested on the endpoints that accept that kind of input." ;;
    access-control)
      printf '%s' "$base One class: AUTHENTICATION AND AUTHORIZATION. Establish what an anonymous caller can do, then whether any state can be changed without a token, cookie or CSRF token. Enumerate object references (ids, keys, slugs) and compare what caller A receives with caller B. Test the state-changing endpoints directly: create/update/cancel-style operations, replay or session controls, and any admin-only path. Report only what the responses prove, and stop after each authorization question has an answer." ;;
    auth-session)
      printf '%s' "$base One class: AUTHENTICATION AND SESSION. Enumerate the auth surface (providers, session, csrf, callback, logout). Test: anonymous access to protected routes, session fixation and rotation on login, whether logout invalidates the session, CSRF token enforcement on state-changing requests, cookie flags (HttpOnly, Secure, SameSite) and whether a session token is exposed to JavaScript. Report only what the responses prove, and stop once each of those questions is answered." ;;
    disclosure)
      printf '%s' "$base One class: INFORMATION DISCLOSURE AND HARDENING. Check security headers and cookie flags per route class (document, API 2xx, API 4xx, static asset); exposed secrets in JavaScript bundles, source maps, config routes, .git, backup and dot files; verbose errors or stack traces; directory listing; and what the reverse proxy reveals about the origin. Report each as a finding with the exact header set or file content that proves it, and stop once the matrix is complete." ;;
    *) die "FAIL: no goal for class $cls" ;;
  esac
}

HOST=$(python3 -c 'import sys,urllib.parse as u;print(u.urlparse(sys.argv[1]).hostname or sys.argv[1])' "$TARGET")
[ -n "$ALLOW_HOST" ] || ALLOW_HOST="$HOST"
LABEL=$(printf '%s' "$HOST" | cut -d. -f1)

declare -a RESULTS=()
for cls in "${CLASSES[@]}"; do
  echo "=== $LABEL / $cls ==="
  out=$(ARTEX_TAILNET="${ARTEX_TAILNET:-1}" "$LAB/scripts/artex-run.sh" \
        --target "$TARGET" --allow-host "$ALLOW_HOST" \
        --name "$LABEL - $cls" --goal "$(goal_for "$cls")" --timeout "$TIMEOUT" 2>&1) || true
  printf '%s\n' "$out" | grep -E 'Status:|Findings:|Egress:|Report:|FAIL:' || true
  status=$(printf '%s\n' "$out" | sed -n 's/^Status: *\([a-z]*\).*/\1/p' | tail -1)
  findings=$(printf '%s\n' "$out" | sed -n 's/^Findings: *\([0-9]*\).*/\1/p' | tail -1)
  report=$(printf '%s\n' "$out" | sed -n 's/^Report: *//p' | tail -1)
  RESULTS+=("$cls|${status:-?}|${findings:-?}|${report:-}")
done

echo
echo "=== suite summary: $LABEL ($SUITE) ==="
printf '%-20s %-10s %-9s %s\n' CLASS STATUS FINDINGS REPORT
for row in "${RESULTS[@]}"; do
  IFS='|' read -r cls status findings report <<<"$row"
  printf '%-20s %-10s %-9s %s\n' "$cls" "$status" "$findings" "$report"
done
