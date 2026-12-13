#!/usr/bin/env python3
"""Make an ARTEX .env reproducible: enforce invariants and generate secrets.

Usage: env-invariants.py PATH

Why this exists: `.env.example` ships the safe values commented out, leaves
POSTGRES_PASSWORD at a placeholder and ARTEX_RUNNER_TOKEN empty — and
docker-compose.yml refuses to start without the runner token (`:?`). A fresh
machine therefore failed at `up.sh`, not at the first task. This script is the
single place that turns the example into a working, reproducible file.

It never overwrites an existing secret, and it never prints a value: only the
key names, and the length of generated ones.
"""
import pathlib
import re
import secrets
import sys

# Non-secret values that must match the reference deployment exactly.
REQUIRED = {
    "ARTEX_BIND_ADDR": "127.0.0.1",
    "ARTEX_SANDBOX": "required",
    "ARTEX_NOISE_PROFILE": "quiet",
    "ARTEX_TASK_BUDGET_TOKENS": "30000000",
    "ARTEX_INTENT_BUDGET_TOKENS": "250000",
    "ARTEX_INTENT_BUDGET_TURNS": "16",
    "ARTEX_DNS_RESOLVERS": "off",
    "ARTEX_UPDATE_CHECK": "0",
}

# Generated only when empty: bootstrap must be safe to re-run.
GENERATED = {
    "POSTGRES_PASSWORD": lambda: secrets.token_urlsafe(24),
    "ARTEX_RUNNER_TOKEN": lambda: secrets.token_urlsafe(32),
}


def set_line(text: str, key: str, value: str) -> str:
    line = f"{key}={value}"
    if re.search(rf"^{key}=", text, flags=re.M):
        return re.sub(rf"^{key}=.*$", line, text, flags=re.M)
    if re.search(rf"^#\s*{key}=", text, flags=re.M):
        return re.sub(rf"^#\s*{key}=.*$", line, text, flags=re.M)
    return text.rstrip("\n") + "\n" + line + "\n"


def get_line(text: str, key: str) -> str:
    m = re.search(rf"^{key}=(.*)$", text, flags=re.M)
    return m.group(1).strip() if m else ""


def main() -> int:
    if len(sys.argv) != 2:
        print("usage: env-invariants.py PATH", file=sys.stderr)
        return 2
    path = pathlib.Path(sys.argv[1])
    try:
        text = path.read_text(encoding="utf-8")
    except OSError as exc:
        print(f"FAIL: cannot read {path}: {exc}", file=sys.stderr)
        return 1

    for key, value in REQUIRED.items():
        text = set_line(text, key, value)

    generated = []
    for key, make in GENERATED.items():
        if not get_line(text, key) or get_line(text, key) in {"change-me-please", "change-me"}:
            text = set_line(text, key, make())
            generated.append(key)

    path.write_text(text, encoding="utf-8")
    path.chmod(0o600)

    print("env invariants: " + ", ".join(f"{k}={v}" for k, v in REQUIRED.items()))
    if generated:
        print("env generated : " + ", ".join(generated) + " (values not printed)")
    else:
        print("env generated : none (secrets already present)")
    return 0


if __name__ == "__main__":
    sys.exit(main())
