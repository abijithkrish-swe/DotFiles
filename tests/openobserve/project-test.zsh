#!/bin/zsh -f
# Project names for folders without a git remote, against a throwaway
# OpenObserve: claude-folder-hook.sh (sent straight to OpenObserve, the way a
# teammate without a collector would), oo_lookup, oo_claude_folders from fake
# transcripts, then every dashboard query that groups by project.
# Run through toolshelf: tools {"openobserve": ""}
#   zsh -f tests/openobserve/project-test.zsh
R=${0:A:h}/../..
T=${TMPDIR:-/tmp}/oo-project-test; rm -rf $T; mkdir -p $T/cfg
cp -R $R/DotFiles/config/openobserve/* $T/cfg/
export OO_CFG=$T/cfg OO_DATA_DIR=$T/data OO_STATE=$T/state OO_AUTH_FILE=$T/auth OO_HTTP_PORT=25685 OO_GRPC_PORT=25686 \
  OO_IMPORT_ROOT=$T/imp OBS_DEVICE=testmac NO_PROXY=127.0.0.1
source $R/DotFiles/zsh.d/64-openobserve.zsh
HOOK=$R/DotFiles/config/agents/claude-folder-hook.sh
SQL=$R/DotFiles/config/dashboards/sql/openobserve
pass=0 fail=0
ok() { if eval "$2"; then (( ++pass )); print "ok   $1"; else (( ++fail )); print "FAIL $1"; fi; }

( export ZO_ROOT_USER_EMAIL=a@example.com ZO_ROOT_USER_PASSWORD='Test#Pass123'; exec sh $T/cfg/run.sh openobserve ${commands[openobserve]} ) > $T/oo.log 2>&1 &
PID=$!
trap "kill $PID 2>/dev/null; wait $PID 2>/dev/null" EXIT
_oo_wait_healthy 60 || { print "FAIL OpenObserve didn't start"; tail -20 $T/oo.log; exit 1; }
AUTH="Basic $(_oo_b64 'a@example.com:Test#Pass123')"
print -n "$AUTH" > $OO_AUTH_FILE
U=$(_oo_url)
NOW=$(( $(date +%s) * 1000000 ))

print "== hook"
out=$(print -r -- '{"session_id":"h1","cwd":"/Users/x/Personal/Learning/Malayalam/","hook_event_name":"UserPromptSubmit","prompt":"secret text"}' \
  | env -i PATH=/usr/bin:/bin HOME=$HOME CLAUDE_FOLDER_HOOK_SYNC=1 \
      OTEL_EXPORTER_OTLP_ENDPOINT=$U/api/default OTEL_EXPORTER_OTLP_PROTOCOL=http/protobuf \
      OTEL_EXPORTER_OTLP_HEADERS="Authorization=${AUTH// /%20},stream-name=claude" \
      OTEL_RESOURCE_ATTRIBUTES="agent.config=myclaude" $HOOK)
ok "prints nothing (prompt hooks add output to context)" '[[ -z $out ]]'
print -r -- '{"session_id":"","cwd":"/x"}' | env -i PATH=/usr/bin:/bin CLAUDE_FOLDER_HOOK_SYNC=1 $HOOK
ok "no session id: exits 0, sends nothing" '[[ $? == 0 ]]'
# Claude doesn't hand its settings' env to hooks: the hook reads them itself.
mkdir -p $T/cfgdir
jq -n --arg u "$U/api/default" --arg h "Authorization=${AUTH// /%20},stream-name=claude" \
  '{env: {OTEL_EXPORTER_OTLP_ENDPOINT: $u, OTEL_EXPORTER_OTLP_PROTOCOL: "http/json", OTEL_EXPORTER_OTLP_HEADERS: $h, OTEL_RESOURCE_ATTRIBUTES: "agent.config=claude"}}' > $T/cfgdir/settings.json
jq -n '{env: {OTEL_RESOURCE_ATTRIBUTES: "agent.config=fromlocal"}}' > $T/cfgdir/settings.local.json
print -r -- '{"session_id":"h2","cwd":"/Users/x/Personal/Learning/Rust","hook_event_name":"SessionStart"}' \
  | env -i PATH=/usr/bin:/bin HOME=$T CLAUDE_CONFIG_DIR=$T/cfgdir CLAUDE_FOLDER_HOOK_SYNC=1 $HOOK

print "== api_request rows (as Claude Code sends them)"
_oo_curl -X POST "$U/api/default/claude/_json" -H "Authorization: $AUTH" -H 'Content-Type: application/json' -d "[
 {\"_timestamp\":$((NOW-5000000)),\"event_name\":\"api_request\",\"session_id\":\"g1\",\"vcs_repository_name\":\"dotfiles\",\"agent_config\":\"claude\",\"model\":\"claude-opus-5-5\",\"cost_usd\":1.0,\"output_tokens\":10,\"input_tokens\":5,\"cache_read_tokens\":100,\"cache_creation_tokens\":0,\"context_window_size\":1000000},
 {\"_timestamp\":$((NOW-4000000)),\"event_name\":\"api_request\",\"session_id\":\"h1\",\"agent_config\":\"myclaude\",\"model\":\"claude-opus-5-5\",\"cost_usd\":2.0,\"output_tokens\":10,\"input_tokens\":5,\"cache_read_tokens\":100,\"cache_creation_tokens\":0,\"context_window_size\":1000000},
 {\"_timestamp\":$((NOW-3000000)),\"event_name\":\"api_request\",\"session_id\":\"t1\",\"agent_config\":\"claude\",\"model\":\"claude-sonnet-5-6\",\"cost_usd\":4.0,\"output_tokens\":10,\"input_tokens\":5,\"cache_read_tokens\":100,\"cache_creation_tokens\":0,\"context_window_size\":1000000},
 {\"_timestamp\":$((NOW-2000000)),\"event_name\":\"api_request\",\"session_id\":\"w1\",\"agent_config\":\"claude\",\"model\":\"claude-sonnet-5-6\",\"cost_usd\":8.0,\"output_tokens\":10,\"input_tokens\":5,\"cache_read_tokens\":100,\"cache_creation_tokens\":0,\"context_window_size\":1000000},
 {\"_timestamp\":$((NOW-1000000)),\"event_name\":\"api_request\",\"session_id\":\"n1\",\"agent_config\":\"claude\",\"model\":\"claude-haiku-5-5\",\"cost_usd\":16.0,\"output_tokens\":10,\"input_tokens\":5,\"cache_read_tokens\":100,\"cache_creation_tokens\":0,\"context_window_size\":1000000}
]" >/dev/null

print "== oo_claude_folders (fake transcripts)"
mkdir -p $T/c1/projects/p $T/c2/projects/q
ts() { date -u -r $(( NOW / 1000000 - $1 )) +%Y-%m-%dT%H:%M:%S.123Z; }
cat > $T/c1/projects/p/t1.jsonl <<EOF
{"type":"user","sessionId":"t1","cwd":"/Users/x/Personal/Learning/Tmux","timestamp":"$(ts 60)"}
{"type":"assistant","sessionId":"t1","cwd":"/Users/x/Personal/Learning/Tmux","timestamp":"$(ts 50)"}
not json at all
{"type":"summary","summary":"no session fields"}
EOF
cat > $T/c2/projects/q/w1.jsonl <<EOF
{"type":"user","sessionId":"w1","cwd":"/Users/x/.mission-control/hubs/personal/worktrees/run-11","timestamp":"$(ts 40)"}
EOF
OO_CLAUDE_CONFIGS="claude=$T/c1 myclaude=$T/c2" oo_claude_folders > $T/folders.out 2>&1
ok "oo_claude_folders sent everything" '[[ $? == 0 ]] && grep -q "0 failed" $T/folders.out || { cat $T/folders.out; false }'
ok "one record per session-hour, bad lines skipped" 'grep -q "claude: 1 session-hours" $T/folders.out && grep -q "myclaude: 1 session-hours" $T/folders.out'

print "== oo_lookup"
ok "init"                     '[[ $(oo_lookup init) == *Saved* ]]'
ok "add"                      '[[ $(oo_lookup add /Users/x/.mission-control/hubs/personal/worktrees/run-11/ Arangrid) == *Saved* ]]'
sleep 5
l=$(oo_lookup list 2>&1)
ok "list shows the row"       '[[ $l == *"worktrees/run-11	Arangrid"* ]] || { print -r -- "   $l"; false }'

print "== dashboard queries"
q() {  # sql file → rows
  local sql=$(grep -v '^--' $SQL/$1.sql)
  _oo_curl -X POST "$U/api/default/_search?type=logs" -H "Authorization: $AUTH" -H 'Content-Type: application/json' \
    -d "{\"query\":{\"sql\":$(print -r -- "$sql" | jq -Rs .),\"start_time\":$((NOW-86400000000)),\"end_time\":$((NOW+60000000)),\"from\":0,\"size\":100}}" \
    | jq -c '.hits // {error: (.message // .)}'
}
r=$(q sc_context_by_project); print "   $r"
proj() { jq -r --arg p "$2" '[.[] | select(.project == $p)] | length' <<< $1; }
ok "git repo wins"                       '(( $(proj $r dotfiles) == 1 ))'
ok "hook folder → folder name"           '(( $(proj $r Malayalam) == 1 ))'
ok "transcript folder → folder name"     '(( $(proj $r Tmux) == 1 ))'
ok "lookup row renames a folder"         '(( $(proj $r Arangrid) == 1 && $(proj $r run-11) == 0 ))'
ok "no folder at all → (no repo)"        '(( $(proj $r "(no repo)") == 1 ))'
for f in cost_by_repo model_by_project sc_project_model sc_cost_per_day_by_project; do
  r=$(q $f)
  ok "$f runs and names projects"        '[[ $(jq -r "type" <<< $r) == array ]] && (( $(proj $r Malayalam) >= 1 )) || { print "   $r"; false }'
done
r=$(q sc_project_model)
ok "cost lands on the right project"     '[[ $(jq -r ".[] | select(.project == \"Malayalam\") | .cost_usd" <<< $r) == 2* ]]'
sleep 1; oo_lookup add /Users/x/.mission-control/hubs/personal/worktrees/run-11 "MC test runs" >/dev/null; sleep 5
r=$(q sc_context_by_project)
ok "a second row for a folder replaces the first, counted once" '(( $(proj $r "MC test runs") == 1 && $(proj $r Arangrid) == 0 )) && [[ $(jq -r "[.[].requests] | add" <<< $r) == 5 ]] || { print "   $r"; false }'
r=$(_oo_curl -X POST "$U/api/default/_search?type=logs" -H "Authorization: $AUTH" -H 'Content-Type: application/json' \
  -d "{\"query\":{\"sql\":\"SELECT * FROM \\\"claude\\\" WHERE event_name = 'session_folder' AND session_id = 'h1'\",\"start_time\":$((NOW-86400000000)),\"end_time\":$((NOW+60000000)),\"from\":0,\"size\":5}}" | jq -c '.hits[0]')
print "   hook record: $r"
ok "hook record: config, trimmed folder, no prompt" '[[ $(jq -r .agent_config <<< $r) == myclaude && $(jq -r .folder <<< $r) == /Users/x/Personal/Learning/Malayalam && $r != *secret* ]]'
r=$(_oo_curl -X POST "$U/api/default/_search?type=logs" -H "Authorization: $AUTH" -H 'Content-Type: application/json' \
  -d "{\"query\":{\"sql\":\"SELECT agent_config, folder FROM \\\"claude\\\" WHERE event_name = 'session_folder' AND session_id = 'h2'\",\"start_time\":$((NOW-86400000000)),\"end_time\":$((NOW+60000000)),\"from\":0,\"size\":5}}" | jq -c '.hits[0]')
print "   from settings.json: $r"
ok "no env: endpoint, headers and config read from the config's settings (local wins)" '[[ $(jq -r .agent_config <<< $r) == fromlocal && $(jq -r .folder <<< $r) == */Rust ]]'

print "$pass passed, $fail failed"
(( fail == 0 ))
