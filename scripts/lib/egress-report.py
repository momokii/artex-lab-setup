#!/usr/bin/env python3
"""Summarise ARTEX per-task egress audit JSONL from stdin.

Input format: lines beginning with "###<task-id>" start a task section; the rest
are JSON objects as written by the per-task egress proxy.

Env: TASK (filter), SINCE (ISO prefix filter), FAIL_ON_DENY ("1" to exit 1).
"""
import collections
import json
import os
import sys


def main() -> int:
    want_task = os.environ.get("TASK") or ""
    since = (os.environ.get("SINCE") or "")[:10]  # date prefix only
    fail_on_deny = os.environ.get("FAIL_ON_DENY") == "1"

    rows: "collections.OrderedDict[str, list]" = collections.OrderedDict()
    malformed = 0
    current = None
    for line in sys.stdin:
        line = line.strip()
        if not line:
            continue
        if line.startswith("###"):
            current = line[3:]
            rows.setdefault(current, [])
            continue
        if current is None:
            continue
        try:
            obj = json.loads(line)
        except ValueError:
            malformed += 1
            continue
        # A truncated last line or a scalar payload must not kill the report, but
        # it must be counted: a dropped line could be the only deny.
        if not isinstance(obj, dict):
            malformed += 1
            continue
        rows[current].append(obj)

    if want_task:
        rows = {k: v for k, v in rows.items() if k == want_task}
    if not rows:
        msg = "no audit entries" + (f" for task {want_task}" if want_task else "")
        print(msg)
        if fail_on_deny:
            print(f"FAIL: {msg} — nothing to prove scope compliance", file=sys.stderr)
            return 1
        return 0

    header = f"{'task':>5}  {'requests':>8}  {'allow':>5}  {'deny':>4}  {'error':>5}  hosts"
    print(header)
    print("-" * len(header))
    deny_total = 0
    error_total = 0
    empty_tasks = 0
    for task in sorted(rows, key=lambda k: int(k) if k.isdigit() else 0):
        raw = rows[task]
        entries = raw
        if since:
            entries = [e for e in entries if str(e.get("ts", ""))[:10] >= since]
        if not entries:
            if raw:
                # The task has audit lines, just none inside --since. Saying
                # "NO-LOG" here would accuse a healthy task.
                print(f"{task:>5}  {0:>8}  {0:>5}  {0:>4}  {0:>5}  none since {since}")
            else:
                # The proxy may have died before writing anything: say so instead
                # of letting the task vanish from the table.
                print(f"{task:>5}  {0:>8}  {0:>5}  {0:>4}  {0:>5}  NO-LOG")
                empty_tasks += 1
            continue
        counts = collections.Counter(e.get("decision", "?") for e in entries)
        hosts = sorted({f"{e.get('host')}:{e.get('port')}" for e in entries})
        deny = counts.get("deny", 0)
        error_total += counts.get("error", 0)
        deny_total += deny
        shown = ", ".join(hosts[:3]) + (f" (+{len(hosts) - 3})" if len(hosts) > 3 else "")
        print(
            f"{task:>5}  {len(entries):>8}  {counts.get('allow', 0):>5}  "
            f"{deny:>4}  {counts.get('error', 0):>5}  {shown}"
        )

    if malformed:
        print(f"\n{malformed} unparseable audit line(s) — inspect them before trusting this table",
              file=sys.stderr)
    if empty_tasks:
        print(f"{empty_tasks} task(s) produced no audit lines at all", file=sys.stderr)

    if fail_on_deny and (deny_total or error_total or malformed or empty_tasks):
        print(
            f"\nFAIL: {deny_total} denied, {error_total} errored, "
            f"{malformed} unparseable line(s), {empty_tasks} empty task(s)",
            file=sys.stderr,
        )
        return 1
    print(
        f"\n{deny_total} denied, {error_total} errored across {len(rows)} task(s)"
    )
    return 0


if __name__ == "__main__":
    sys.exit(main())
