#!/usr/bin/env python3
"""Print the id of the LLM profile named in argv[2] from the JSON in argv[1].

Used by api-setup.sh so a re-run updates the existing profile instead of
inserting a duplicate (the llm_profiles name column is unique).

Accepts either a bare list or an object with a "profiles" key, because the
list endpoint has used both shapes.
"""
import json
import sys


def main() -> int:
    if len(sys.argv) != 3:
        return 2
    name = sys.argv[2]
    try:
        with open(sys.argv[1], encoding="utf-8") as fh:
            doc = json.load(fh)
    except (OSError, json.JSONDecodeError):
        return 1
    rows = doc if isinstance(doc, list) else doc.get("profiles", doc)
    if not isinstance(rows, list):
        return 1
    for row in rows:
        if isinstance(row, dict) and row.get("name") == name:
            print(row.get("id") or "")
            return 0
    return 1


if __name__ == "__main__":
    sys.exit(main())
