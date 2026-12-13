#!/usr/bin/env python3
"""Turn one ARTEX task dump into a `brain put` envelope.

Input : JSON on stdin — {"task": {...}, "targets": [...], "findings": [...],
        "report": "/abs/path.zip"}
Output: the JSON envelope the vault contract expects, on stdout.

The vault (`~/brain/docs/contract.md`) owns frontmatter, ids and idempotency:
`source` + `source_id` is the key, so re-exporting a task updates the same note
instead of creating a second one. The body must not open its own frontmatter
block, and it must not contain a link to a note that does not exist — the vault
checker rolls that back — so the report path is written as inline code.
"""
import json
import re
import sys

SOURCE = "artex-lab"
SEVERITY_ORDER = {"critical": 0, "high": 1, "medium": 2, "low": 3}
SEVERITIES = ("critical", "high", "medium", "low")


def slug(text: str, limit: int = 60) -> str:
    s = re.sub(r"[^a-z0-9]+", "-", (text or "").lower()).strip("-")
    return s[:limit].strip("-") or "task"


def one_line(text: str, limit: int = 160) -> str:
    flat = " ".join((text or "").split())
    if len(flat) <= limit:
        return flat
    # Truncating mid-parenthesis produced titles ending in "(" — strip dangling
    # punctuation after the cut so the vault filename stays readable.
    cut = flat[: limit - 1].rstrip()
    while cut and cut[-1] in "(-–—,;:/":
        cut = cut[:-1].rstrip()
    return cut + "…"


def cell(text: str, limit: int = 110) -> str:
    # A pipe inside a table cell would split the row.
    flat = one_line(text, limit).replace("|", "\\|")
    return flat or "—"


def main() -> int:
    try:
        dump = json.load(sys.stdin)
    except ValueError as exc:
        print(f"FAIL: cannot parse task dump: {exc}", file=sys.stderr)
        return 2

    task = dump.get("task") or {}
    findings = [f for f in (dump.get("findings") or []) if isinstance(f, dict)]
    targets = [t for t in (dump.get("targets") or []) if t]

    tid = task.get("id")
    if not tid:
        print("FAIL: task dump has no task.id", file=sys.stderr)
        return 2

    name = task.get("name") or ""
    target = targets[0] if targets else one_line(task.get("goal", ""), 40)
    counts = {s: 0 for s in SEVERITIES}
    for f in findings:
        sev = (f.get("severity") or "").lower()
        if sev in counts:
            counts[sev] += 1

    findings.sort(key=lambda f: (SEVERITY_ORDER.get((f.get("severity") or "").lower(), 9), f.get("id") or 0))

    title = f"ARTEX task {tid} — {target or 'unknown target'}"
    # The runner names tasks "<target> - <profile>", so repeating the name would
    # just say the target twice.
    if name and target and target not in name:
        title += f" ({one_line(name, 55)})"

    lines = [
        f"Hasil assessment ARTEX untuk `{target or 'unknown'}` (task {tid}, status {task.get('status') or '?'}).",
        "",
        "## Ringkasan",
        "",
        f"- Task: `{tid}` — {one_line(name) or 'tanpa nama'}",
        f"- Target: `{target or 'unknown'}`",
        f"- Status: {task.get('status') or '?'}",
        f"- Temuan: {len(findings)} "
        + ", ".join(f"{s} {counts[s]}" for s in SEVERITIES),
        f"- Dibuat: {task.get('created') or '?'}",
    ]
    if dump.get("report"):
        lines.append(f"- Report: `{dump['report']}`")
    if task.get("goal"):
        lines += ["", "## Goal", "", one_line(task.get("goal"), 400)]

    lines += ["", "## Temuan", ""]
    if findings:
        lines += ["| severity | kelas | temuan | status |", "|---|---|---|---|"]
        for f in findings:
            lines.append(
                "| {} | {} | {} | {} |".format(
                    (f.get("severity") or "?").lower(),
                    cell(f.get("vulnclass") or "—", 28),
                    cell(f.get("name") or f.get("summary") or "(tanpa nama)"),
                    (f.get("status") or "open").lower(),
                )
            )
    else:
        lines.append("Tidak ada temuan yang tercatat untuk task ini.")

    lines += [
        "",
        "## Cara mengulang",
        "",
        "```bash",
        "cd ~/cybersec/artex-lab",
        f"ARTEX_TAILNET=1 ./scripts/artex-run.sh --target {target or '<target>'} \\",
        "  --name \"...\" --goal-file scripts/goals/all-rounder.md --timeout 7200",
        "```",
    ]

    body = "\n".join(lines).rstrip() + "\n"
    # The vault rejects a body that opens a second frontmatter block.
    if body.lstrip().startswith("---"):
        body = "\n" + body

    envelope = {
        "title": title,
        "source": SOURCE,
        "source_id": f"artex-task-{tid}",
        "type": "note",
        "body": body,
        "tags": ["artex", "assessment"]
        + ([slug(target.split(".")[0], 20)] if target else []),
        "project": "kelanach",
        "extra": {
            "artex_task": str(tid),
            "artex_target": target or "",
            "artex_status": task.get("status") or "",
            "artex_findings": len(findings),
            # No export timestamp here: a volatile field makes every re-export a
            # change, and the vault's source+source_id idempotency turns into a
            # no-op only when the payload is byte-identical. The vault keeps
            # created/updated itself.
        },
    }
    json.dump(envelope, sys.stdout, ensure_ascii=False)
    sys.stdout.write("\n")
    return 0


if __name__ == "__main__":
    sys.exit(main())
