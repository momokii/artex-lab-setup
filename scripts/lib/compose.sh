#!/usr/bin/env bash
# Shared helpers for the lab scripts. Sourced, not executed.
#
# Why: the compose file list, the UI URL and the port constants were duplicated
# in up/status/down/verify. Each copy could drift, and a missing .env line made
# two of them die silently under `set -e`. One definition, one error message.

# shellcheck shell=bash

LAB="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
ARTEX_DIR="$LAB/artex"

# Ports published by docker-compose.yml. UI_PORT is the container-side port; the
# host side is 8787 in the default profile and ARTEX_TAILNET_PORT in the tailnet
# profile. 8788 is the recording proxy and is loopback in every profile.
UI_PORT=8787
# shellcheck disable=SC2034 # read by verify.sh after this file is sourced
PROXY_PORT=8788

die() {
  printf '%s\n' "$*" >&2
  exit 1
}

# env_value KEY — read one value from artex/.env without sourcing it (a sourced
# .env would execute arbitrary shell and export every secret into child procs).
env_value() {
  local key="$1" line
  line=$(grep -E "^${key}=" "$ARTEX_DIR/.env" 2>/dev/null | tail -1) || return 1
  [ -n "$line" ] || return 1
  printf '%s' "${line#*=}"
}

# require_env KEY — print the value or fail.
#
# Returns non-zero instead of calling die(): a helper that exits from inside a
# command substitution only kills the subshell, and the caller's `printf` still
# succeeds — which is how `UI=$(ui_url)` used to end up as "http://:8790" while
# the script carried on.
require_env() {
  local key="$1" value
  value=$(env_value "$key") || {
    printf 'FAIL: %s is missing from artex/.env (required for ARTEX_TAILNET=1)\n' "$key" >&2
    return 1
  }
  [ -n "$value" ] || {
    printf 'FAIL: %s is empty in artex/.env (required for ARTEX_TAILNET=1)\n' "$key" >&2
    return 1
  }
  printf '%s' "$value"
}

# True when the operator asked for the opt-in Tailnet publish.
tailnet_enabled() {
  [ "${ARTEX_TAILNET:-0}" = "1" ]
}

# compose_files — the -f list for the current profile, one per line.
compose_files() {
  printf '%s\n' -f docker-compose.yml -f ../docker-compose.lab.yml
  if tailnet_enabled; then
    printf '%s\n' -f ../docker-compose.tailnet.yml
  fi
}

# ui_url — where the UI is published for the current profile. Returns non-zero
# (with the reason on stderr) when the tailnet profile is missing its settings.
ui_url() {
  local tip tport
  if tailnet_enabled; then
    tip=$(require_env ARTEX_TAILNET_IP) || return 1
    tport=$(require_env ARTEX_TAILNET_PORT) || return 1
    printf 'http://%s:%s' "$tip" "$tport"
  else
    printf 'http://127.0.0.1:%s' "$UI_PORT"
  fi
}

# enter_lab — move into artex/ and refuse to run before bootstrap.
enter_lab() {
  cd "$ARTEX_DIR" || die "FAIL: $ARTEX_DIR not found"
  [ -f .env ] || die "FAIL: artex/.env missing; run scripts/bootstrap.sh first"
}

# docker compose with the profile's file list.
dc() {
  local files=()
  mapfile -t files < <(compose_files)
  docker compose "${files[@]}" "$@"
}

# curl_auth_conf FILE TOKEN — write a 0600 curl config holding the bearer header.
#
# The token used to be passed as `-H "Authorization: Bearer $JWT"`, which any
# local user can read from `ps`. curl -K reads it from a file instead.
curl_auth_conf() {
  local file="$1" token="$2"
  umask 077
  printf 'header = "Authorization: Bearer %s"\n' "$token" > "$file"
  chmod 600 "$file"
}

# probe_other_profile — when the requested profile's UI does not answer, check
# whether the other profile's URL does. Starting the stack with ARTEX_TAILNET=1
# and then running a script without it (or the reverse) is the easy mistake, and
# the hint is cheaper than a bare "connection refused".
probe_other_profile() {
  local url code tip tport
  if tailnet_enabled; then
    url="http://127.0.0.1:$UI_PORT"
  else
    tip=$(env_value ARTEX_TAILNET_IP 2>/dev/null || true)
    tport=$(env_value ARTEX_TAILNET_PORT 2>/dev/null || true)
    [ -n "$tip" ] && [ -n "$tport" ] || return 0
    url="http://$tip:$tport"
  fi
  code=$(curl -sS -o /dev/null -w '%{http_code}' --max-time 3 "$url/api/auth/status" 2>/dev/null || true)
  [ "$code" = "200" ] || return 0
  if tailnet_enabled; then
    echo "hint: the UI answers on $url — it was started WITHOUT the tailnet profile; drop ARTEX_TAILNET=1." >&2
  else
    echo "hint: the UI answers on $url — it was started WITH the tailnet profile; add ARTEX_TAILNET=1." >&2
  fi
}

# require_ui_ready — fail fast with an actionable message when the panel does not
# answer. Without this, a script started under the wrong profile reports a bare
# curl exit code instead of "add ARTEX_TAILNET=1".
require_ui_ready() {
  local url="$1" code
  code=$(curl -sS -o /dev/null -w '%{http_code}' --max-time 5 "$url/api/auth/status" 2>/dev/null || true)
  [ "$code" = "200" ] && return 0
  probe_other_profile
  die "FAIL: $url/api/auth/status answered '${code:-no response}'; is the stack up (./scripts/status.sh)?"
}

# resolve_private_ip — resolve a target host to one IPv4 address.
resolve_private_ip() {
  local host="$1" cid ip
  # ahostsv4 only: `getent hosts localhost` can answer ::1, and "::1/32" is a
  # meaningless scope entry that would silently fail the /32 check later.
  ip=$(getent ahostsv4 "$host" 2>/dev/null | awk 'NR==1{print $1}')
  if [ -n "${ip:-}" ]; then printf '%s' "$ip"; return 0; fi
  for cid in $(docker ps -q 2>/dev/null); do
    # Match the container name or any network alias equal to the host: docker's
    # embedded DNS answers for both, and the alias is what compose service names
    # become on a shared network. Placeholders keep the go-template output
    # aligned with the two fields read below.
    if docker inspect -f '{{.Name}} {{range $n,$v := .NetworkSettings.Networks}}{{range $v.Aliases}}{{.}} {{end}}{{end}}' "$cid" 2>/dev/null \
       | tr ' ' '\n' | sed 's|^/||' | grep -qx "$host"; then
      docker inspect -f '{{range .NetworkSettings.Networks}}{{.IPAddress}} {{end}}' "$cid" 2>/dev/null | awk '{print $1; exit}'
      return 0
    fi
  done
  return 1
}

# blocked_address_reason ADDRESS — print why an address must never be approved,
# or nothing when it is an ordinary lab address.
#
# CGNAT (Tailscale) and loopback are refused unconditionally: approving them as
# operator scope is exactly how a lab scan turns into a scan of the host or the
# tailnet, and no flag is allowed to override that.
# metadata_address_reason ADDRESS — print why an address is refused outright.
# Link-local and cloud metadata endpoints are not targets anyone owns: 169.254/16
# carries 169.254.169.254 (AWS/GCP/Azure), and the two extra hosts below are the
# Alibaba and Azure equivalents. Multicast/reserved are refused for the same
# reason. Everything else — public, LAN, tailnet, loopback — is left to the
# operator, who named the target explicitly.
metadata_address_reason() {
  python3 - "$1" <<'PY'
import ipaddress, sys
try:
    addr = ipaddress.ip_address(sys.argv[1])
except ValueError:
    print("not an IP address")
    raise SystemExit(0)
if addr.is_link_local:
    print("link-local/metadata (169.254.0.0/16)")
elif str(addr) in ("100.100.100.200", "168.63.129.16") or addr == ipaddress.ip_address("fd00:ec2::254"):
    print("cloud metadata")
elif addr.is_multicast or addr.is_reserved:
    print("multicast/reserved")
PY
}

blocked_address_reason() {
  python3 - "$1" <<'PY'
import ipaddress, sys
try:
    addr = ipaddress.ip_address(sys.argv[1])
except ValueError:
    print("not an IP address")
    raise SystemExit(0)
if addr.version != 4:
    print("IPv6 is not supported by the sandbox allowlist")
elif addr in ipaddress.ip_network("100.64.0.0/10"):
    print("Tailscale/CGNAT range (100.64.0.0/10)")
elif addr.is_loopback:
    print("loopback")
elif addr.is_link_local:
    print("link-local (169.254.0.0/16)")
elif addr.is_multicast or addr.is_reserved:
    print("multicast/reserved")
PY
}
