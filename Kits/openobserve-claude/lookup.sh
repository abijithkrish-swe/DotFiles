#!/bin/bash
# lookup.sh: folder → project names for the "AI spend & context" dashboard.
#
# Dashboards name a project from the git repo Claude reports. For a folder
# without a git remote they use the folder's own name, unless this table
# (OpenObserve enrichment table "project_lookup", columns folder,project) has
# a row for it. The newest row for a folder wins.
#
#   ./lookup.sh list                       show the rows
#   ./lookup.sh add <folder> <project>     name a folder (or rename it again)
#   ./lookup.sh remove <folder>            back to the folder's own name
#   ./lookup.sh init                       create the table (once, at setup)
#
# The same can be done in the UI: Pipelines → Enrichment tables.
#
# Login: the Authorization header from OTEL_EXPORTER_OTLP_HEADERS in
# settings.local.json, else settings.json, in ~/.claude (or
# $CLAUDE_CONFIG_DIR): the same place Claude Code and the hook read, and
# set-token.sh writes. OO_AUTH="Basic …" overrides it. OO_URL (default
# http://127.0.0.1:5080) and OO_ORG (default "default") choose the server.
# The login is never printed, and reaches curl on stdin (not in `ps`).
# Exit status: 0 when the server accepted the change, 1 otherwise.
set -u
URL=${OO_URL:-http://127.0.0.1:5080}
ORG=${OO_ORG:-default}
TABLE=project_lookup
JQ=$(command -v jq || echo /usr/bin/jq)
[[ -x "$JQ" ]] || { echo "lookup.sh: needs jq (macOS 15 has /usr/bin/jq)" >&2; exit 1; }

auth=${OO_AUTH:-}
cfg_dir=${CLAUDE_CONFIG_DIR:-$HOME/.claude}
if [[ -z "$auth" ]]; then
  headers=
  for f in "$cfg_dir/settings.local.json" "$cfg_dir/settings.json"; do
    headers=$("$JQ" -r '.env.OTEL_EXPORTER_OTLP_HEADERS // empty' "$f" 2>/dev/null)
    [[ -n "$headers" ]] && break
  done
  IFS=',' read -r -a pairs <<<"$headers"
  for kv in ${pairs[@]+"${pairs[@]}"}; do   # bash 3.2 + set -u: empty array guard
    k=$(tr -d ' ' <<<"${kv%%=*}" | tr 'A-Z' 'a-z')
    if [[ "$k" == authorization ]]; then v=${kv#*=}; auth=${v//%20/ }; fi
  done
fi
[[ -n "$auth" ]] || { echo "lookup.sh: no login: run ./set-token.sh, or set OO_AUTH" >&2; exit 1; }

# curl with the login as a config line on stdin; "$@" must not read stdin.
c() { printf 'header = "Authorization: %s"\n' "$auth" | curl -K - -sS --noproxy '*' -m 20 "$@"; }

upload() {  # folder project → prints the server's answer; fails unless it saved
  local csv out code; csv=$(mktemp "${TMPDIR:-/tmp}/lookup.XXXXXX")
  { echo 'folder,project'; printf '"%s","%s"\n' "${1//\"/\"\"}" "${2//\"/\"\"}"; } > "$csv"
  out=$(c -w '\n%{http_code}' -X POST "$URL/api/$ORG/enrichment_tables/$TABLE?append=true" -F "file=@$csv")
  rm -f "$csv"
  code=${out##*$'\n'}
  "$JQ" -r '.message // .' <<<"${out%$'\n'*}" 2>/dev/null || echo "${out%$'\n'*}"
  [[ "$code" == 200 ]] || { echo "lookup.sh: not saved (HTTP $code)" >&2; return 1; }
}

# A folder as Claude reports it: absolute, no trailing slash. An existing
# folder is resolved; a deleted one is taken as written.
abspath() {
  local p=${1%/}
  [[ "$p" == "~"* ]] && p="$HOME${p#\~}"
  if [[ -d "$p" ]]; then (cd "$p" && pwd); else [[ "$p" == /* ]] && echo "$p" || echo "$PWD/$p"; fi
}

case "${1:-list}" in
  list)
    now=$(( $(date +%s) * 1000000 + 60000000 ))
    c -X POST "$URL/api/$ORG/_search?type=enrichment_tables" -H 'Content-Type: application/json' \
      -d "{\"query\":{\"sql\":\"SELECT folder, project, _timestamp FROM \\\"$TABLE\\\" ORDER BY _timestamp\",\"start_time\":1577836800000000,\"end_time\":$now,\"from\":0,\"size\":10000}}" \
      | "$JQ" -r 'if .hits then ([.hits[] | select(.folder != "/nonexistent")] | group_by(.folder) | map(last)
                     | .[] | select(.project != "") | "\(.folder)\t\(.project)")
                  else "lookup.sh: \(.message // .error // "no table yet: ./lookup.sh init")" end' ;;
  add)
    [[ $# -eq 3 && -n "$3" ]] || { echo "usage: lookup.sh add <folder> <project>" >&2; exit 2; }
    upload "$(abspath "$2")" "$3" ;;
  remove)
    [[ $# -eq 2 ]] || { echo "usage: lookup.sh remove <folder>" >&2; exit 2; }
    upload "$(abspath "$2")" "" ;;
  init)
    # A header alone leaves no columns to join on: one placeholder row keeps them.
    upload /nonexistent "" || exit 1
    # A panel fails ("unknown field") while a column it reads doesn't exist yet,
    # e.g. `error` until Claude's first API error. One record that no panel
    # counts (event_name kit_schema) creates them all in the claude stream.
    now=$(( $(date +%s) * 1000000 ))
    c -X POST "$URL/api/$ORG/claude/_json" -H 'Content-Type: application/json' -d "[{
      \"_timestamp\": $now, \"event_name\": \"kit_schema\", \"session_id\": \"\", \"agent_config\": \"\",
      \"anthropic_plan\": \"\", \"model\": \"\", \"error\": \"\", \"vcs_repository_name\": \"\", \"folder\": \"\",
      \"cost_usd\": 0.0, \"input_tokens\": 0, \"output_tokens\": 0, \"cache_read_tokens\": 0,
      \"cache_creation_tokens\": 0, \"context_window_size\": 0 }]" \
      | "$JQ" -re 'if (.status[0].successful // 0) == 1 then "Created the claude stream'"'"'s columns" else "lookup.sh: \(.message // .)" | halt_error(1) end' ;;
  *) echo "usage: lookup.sh list | add <folder> <project> | remove <folder> | init" >&2; exit 2 ;;
esac
