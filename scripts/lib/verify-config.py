#!/usr/bin/env python3
"""Assert the published-port invariants from a resolved compose config.

Reads `docker compose ... config --format json` on stdin (or from argv[1]) and
checks, in the mode named by argv[2] (default|tailnet):

  * the UI is published exactly where the profile says, never on 0.0.0.0
  * the recording proxy is loopback-only in every profile
  * the tailnet profile no longer carries the loopback UI publish (proves the
    `!override` tag was honoured rather than the list being appended to)
  * juice-shop has no host port at all

Parsing JSON instead of grepping the YAML text keeps this independent of the
field order Compose happens to print, which is what made the earlier grep
version pass or fail by accident.
"""
import ipaddress
import json
import os
import sys

UI_TARGET = 8787
PROXY_TARGET = 8788


def die(msg):
    print(f"FAIL: {msg}", file=sys.stderr)
    raise SystemExit(1)


def load():
    if len(sys.argv) > 2 and sys.argv[1] != "-":
        with open(sys.argv[1], encoding="utf-8") as fh:
            return json.load(fh)
    return json.load(sys.stdin)


def published_ports(doc, service):
    svc = doc.get("services", {}).get(service)
    if svc is None:
        die(f"service {service} is missing from the resolved config")
    out = []
    for entry in svc.get("ports") or []:
        out.append(
            {
                "host_ip": entry.get("host_ip") or "",
                "published": str(entry.get("published") or ""),
                "target": int(entry.get("target") or 0),
                "protocol": (entry.get("protocol") or "tcp").lower(),
            }
        )
    return out


def check_wildcard(ports, where):
    for p in ports:
        if p["host_ip"] in ("", "0.0.0.0", "::", "[::]"):
            die(f"{where} publishes on a wildcard address: {p}")


def main():
    mode = sys.argv[2] if len(sys.argv) > 2 else "default"
    doc = load()

    ui = [p for p in published_ports(doc, "artex") if p["target"] == UI_TARGET]
    proxy = [p for p in published_ports(doc, "artex") if p["target"] == PROXY_TARGET]
    check_wildcard(ui + proxy, f"artex ({mode} profile)")

    if len(proxy) != 1:
        die(f"expected exactly one publish for the {PROXY_TARGET} proxy, got {len(proxy)}")
    if proxy[0]["host_ip"] != "127.0.0.1":
        die(f"proxy {PROXY_TARGET} is not loopback-only: {proxy[0]}")

    if mode == "default":
        if len(ui) != 1:
            die(f"expected exactly one UI publish, got {len(ui)}")
        if ui[0]["host_ip"] != "127.0.0.1" or ui[0]["published"] != "8787":
            die(f"UI is not 127.0.0.1:8787 in the default profile: {ui[0]}")
        print("verify: default ui=127.0.0.1:8787 wildcard-bind=no proxy=loopback")
    elif mode == "tailnet":
        tip = os.environ.get("TIP", "")
        tport = os.environ.get("TPORT", "")
        if not tip or not tport:
            die("TIP/TPORT not set for the tailnet profile check")
        addr = ipaddress.ip_address(tip)
        if addr not in ipaddress.ip_network("100.64.0.0/10"):
            die(f"ARTEX_TAILNET_IP is not a tailscale0 address (100.64.0.0/10): {tip}")
        if len(ui) != 1:
            die(f"expected exactly one UI publish, got {len(ui)}: {ui}")
        if ui[0]["host_ip"] != tip or ui[0]["published"] != tport:
            die(f"UI is not {tip}:{tport} in the tailnet profile: {ui[0]}")
        stale = [p for p in ui if p["published"] == "8787"]
        if stale:
            die(f"loopback UI publish survived; the overlay appended instead of replacing: {stale}")
        print(
            f"verify: tailnet-profile ui={tip}:{tport} loopback-{PROXY_TARGET}=yes "
            f"wildcard-bind=no stale-8787=no"
        )
    else:
        die(f"unknown mode {mode!r} (default|tailnet)")

    juice = published_ports(doc, "juice-shop")
    if juice:
        die(f"juice-shop has a host port: {juice}")

    # Anything else that publishes is a surprise: a stray publish is how a target
    # or an internal port ends up reachable without anyone noticing. Only artex
    # is allowed to publish, and only the two ports checked above.
    stray = []
    for name in sorted(doc.get("services") or {}):
        if name == "artex":
            continue
        ports = published_ports(doc, name)
        if ports:
            stray.append((name, ports))
    if stray:
        die(f"unexpected host port(s) on service(s) other than artex: {stray}")
    print("verify: no-other-service-publishes")


if __name__ == "__main__":
    main()
