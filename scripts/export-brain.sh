#!/usr/bin/env bash
# Export ARTEX results to the second brain (Obsidian vault) — on demand.
#
# Writes go through `brain put`, never direct Markdown: the vault API owns the
# frontmatter, the idempotency key (source + source_id), the secret scan, the
# lock and the rollback when its checker fails (rules #8 and #11 of
# ~/brain/AGENTS.md). `brain put` refuses 10 Projects/, 40 Archive/ and 90 Meta/,
# so the destination is 20 Areas/.
#
# Dry run is the default. Nothing reaches the vault until --apply.
#
# Usage:
#   ./scripts/export-brain.sh --task 33            # preview one task
#   ./scripts/export-brain.sh --all                # preview every task with findings
#   ./scripts/export-brain.sh --task 33 --apply    # write it
#   ./scripts/export-brain.sh --all --apply --push # write, commit and push
set -euo pipefail
# shellcheck source=lib/compose.sh
. "$(dirname "${BASH_SOURCE[0]}")/lib/compose.sh"
enter_lab

TASK=""
ALL=0
APPLY=0
PUSH=0
ZONE="${BRAIN_ZONE:-20 Areas}"
while [ $# -gt 0 ]; do
  case "$1" in
    --task) TASK="${2:?--task needs an id}"; shift 2 ;;
    --all) ALL=1; shift ;;
    --apply) APPLY=1; shift ;;
    --push) PUSH=1; APPLY=1; shift ;;
    --zone) ZONE="${2:?--zone needs a name}"; shift 2 ;;
    -h|--help) sed -n '2,16p' "$0"; exit 0 ;;
    *) die "unknown argument: $1" ;;
  esac
done
[ "$ALL" = 1 ] || [ -n "$TASK" ] || die "FAIL: give --task <id> or --all"

command -v brain >/dev/null 2>&1 || die "FAIL: brain CLI not found in PATH"
[ -d "$HOME/brain" ] || die "FAIL: ~/brain not found"

WORK=$(mktemp -d); trap 'rm -rf "$WORK"' EXIT

psql_json() { # one JSON document describing a task
  dc exec -T postgres psql -U "${POSTGRES_USER:-artex}" -d "${POSTGRES_DB:-artex}" -tAc "$1"
}

task_ids() {
  if [ "$ALL" = 1 ]; then
    psql_json "select id from tasks where id in (select distinct task_id from findings where task_id is not null) order by id;"
  else
    printf '%s\n' "$TASK"
  fi
}

report_path() { # latest exported report for a task, if any
  local f
  f=$(ls -1t "$LAB"/reports/task-"$1"-*.zip 2>/dev/null | head -1 || true)
  printf '%s' "$f"
}

count=0
for tid in $(task_ids); do
  [ -n "$tid" ] || continue
  dump="$WORK/task-$tid.json"
  psql_json "select json_build_object(
      'task', (select json_build_object('id', t.id, 'name', coalesce(t.name,''), 'status', t.status,
                                        'goal', t.goal, 'created', t.created_at, 'completed', t.completed_at)
               from tasks t where t.id = $tid),
      'targets', (select coalesce(json_agg(coalesce(s.domain, s.net::text)), '[]'::json)
                  from task_scope s where s.task_id = $tid and coalesce(s.domain, s.net::text) is not null),
      'findings', (select coalesce(json_agg(json_build_object(
                        'id', f.id, 'severity', f.severity, 'name', f.name, 'summary', f.summary,
                        'vulnclass', f.vulnclass, 'status', f.status)), '[]'::json)
                   from findings f where f.task_id = $tid)
  );" > "$dump"

  [ -s "$dump" ] || { printf 'FAIL  task %s: empty dump\n' "$tid" >&2; continue; }

  REP=$(report_path "$tid")
  printf '%s' "$REP" > "$WORK/report-$tid"

  python3 - "$dump" "$WORK/report-$tid" > "$WORK/env-$tid.json" <<'PY'
import json, sys
dump = json.load(open(sys.argv[1]))
dump["report"] = open(sys.argv[2]).read().strip()
json.dump(dump, open(sys.argv[1] + ".merged", "w"))
PY
  python3 "$LAB/scripts/lib/brain-envelope.py" < "$dump.merged" > "$WORK/env-$tid.json"

  title=$(python3 -c 'import json,sys;print(json.load(open(sys.argv[1]))["title"])' "$WORK/env-$tid.json")
  findings=$(python3 -c 'import json,sys;print(json.load(open(sys.argv[1]))["extra"]["artex_findings"])' "$WORK/env-$tid.json")

  if [ "$APPLY" != "1" ]; then
    printf 'DRY   task %-3s  %s finding  zone="%s"  title="%s"\n' "$tid" "$findings" "$ZONE" "$title"
    python3 -c 'import json,sys;print(json.load(open(sys.argv[1]))["body"])' "$WORK/env-$tid.json" | sed 's/^/      /' | head -12
    echo
    count=$((count+1))
    continue
  fi

  # ALWAYS commit. The vault watcher's pathspec covers 10 Projects/, 40 Archive/,
  # Home.md and 90 Meta/ (tools/watch.py:261-266) — NOT 20 Areas/ — so a note
  # written without --commit would sit dirty in the working tree forever and
  # never reach the remote.
  args=(put --file "$WORK/env-$tid.json" --zone "$ZONE")
  if [ "$PUSH" = "1" ]; then args+=(--push); else args+=(--commit); fi
  if out=$(brain "${args[@]}" 2>&1); then
    ok=$(printf '%s' "$out" | python3 -c 'import json,sys;d=json.load(sys.stdin);print("yes" if d.get("ok") else "no")' 2>/dev/null || echo "?")
    changed=$(printf '%s' "$out" | python3 -c 'import json,sys;d=json.load(sys.stdin);print(str(d.get("changed")).lower())' 2>/dev/null || echo "?")
    path=$(printf '%s' "$out" | python3 -c 'import json,sys;d=json.load(sys.stdin);print(d.get("path") or "")' 2>/dev/null || echo "")
    if [ "$ok" = "yes" ]; then
      printf 'WROTE task %-3s  %s finding  changed=%-5s %s\n' "$tid" "$findings" "$changed" "$path"
      count=$((count+1))
    else
      printf 'FAIL  task %s: %s\n' "$tid" "$(printf '%s' "$out" | head -c 200)" >&2
    fi
  else
    printf 'FAIL  task %s: %s\n' "$tid" "$(printf '%s' "$out" | head -c 300)" >&2
  fi
done

if [ "$APPLY" = "1" ]; then
  printf '\n%s task exported to %s (brain put --commit)\n' "$count" "$ZONE"
else
  printf '%s task previewed; nothing written (add --apply)\n' "$count"
fi
