#!/bin/zsh -f
# The teammate kit, end to end, as its README says, on a throwaway OpenObserve:
# build + unzip, install, first start (admin), service account, settings from
# claude-settings.example.json, Claude-shaped OTLP sent with exactly the
# headers those settings give each signal, the folder hook, lookup.sh, the
# dashboard import, then every panel's query.
# Run through toolshelf: tools {"openobserve": ""}
#   zsh -f tests/kit/openobserve-claude-test.zsh
R=${0:A:h}/../..
T=${TMPDIR:-/tmp}/kit-test; rm -rf $T; mkdir -p $T
P=25695
pass=0 fail=0
ok() { if eval "$2"; then (( ++pass )); print "ok   $1"; else (( ++fail )); print "FAIL $1"; fi; }
C() { curl -sS --noproxy '*' -m 20 "$@"; }

print "== build and unzip"
sh $R/Kits/openobserve-claude/build.sh > $T/build.out 2>&1
ok "build.sh made the zip"               '[[ -f $R/Kits/openobserve-claude/dist/openobserve-claude-kit.zip ]] || { cat $T/build.out; false }'
( cd $T && unzip -q $R/Kits/openobserve-claude/dist/openobserve-claude-kit.zip )
K=$T/openobserve-claude-kit
for f in README.md claude-settings.example.json lookup.sh set-token.sh project_lookup.csv hooks/claude-folder-hook.sh openobserve/run.sh openobserve/openobserve.env openobserve/com.openobserve.server.plist dashboards/ai-spend.json; do
  ok "kit has $f" '[[ -s $K/$f ]]'
done
ok "scripts are executable"              '[[ -x $K/lookup.sh && -x $K/set-token.sh && -x $K/hooks/claude-folder-hook.sh && -x $K/openobserve/run.sh ]]'
ok "settings example is valid JSON"      'jq empty $K/claude-settings.example.json'
ok "no %20 in the settings, no Basic%20 in the README" '! grep -q "%20" $K/claude-settings.example.json && ! grep -q "Basic%20" $K/README.md'
ok "env has the kit header, not ours"    '! grep -q oo_restart $K/openobserve/openobserve.env && grep -q ZO_TELEMETRY=false $K/openobserve/openobserve.env'
ok "nothing points outside the kit"      '! grep -n -i -E "Docs/|oo_[a-z]|signoz|myclaude|toolshelf" $K/openobserve/openobserve.env $K/hooks/claude-folder-hook.sh'
ok "no Waiting tab in the kit dashboard" '[[ $(jq -r "[.tabs[].name] | join(\",\")" $K/dashboards/ai-spend.json) == Spend,Context,Limits ]]'
ok "plist is valid"                      'plutil -lint -s $K/openobserve/com.openobserve.server.plist'

print "== install (README steps 1-2)"
I=$T/home/.local/openobserve; mkdir -p $I/bin
ln -s ${commands[openobserve]} $I/bin/openobserve
cp $K/openobserve/run.sh $K/openobserve/openobserve.env $I/
print "ZO_HTTP_PORT=$P\nZO_GRPC_PORT=$((P+1))" >> $I/openobserve.env   # test ports
( export HOME=$T/home ZO_ROOT_USER_EMAIL=a@example.com ZO_ROOT_USER_PASSWORD='Test#Pass123'; exec sh $I/run.sh ) > $T/oo.log 2>&1 &
PID=$!
trap "kill $PID 2>/dev/null; wait $PID 2>/dev/null" EXIT
U=http://127.0.0.1:$P
for i in {1..60}; do C -o /dev/null -f $U/healthz 2>/dev/null && break; sleep 1; done
ok "run.sh starts OpenObserve, data in ~/.local/share" '[[ -d $T/home/.local/share/openobserve ]] && C -f $U/healthz >/dev/null'
ADMIN="Basic $(print -rn 'a@example.com:Test#Pass123' | base64)"

print "== service account (step 4)"
tok=$(C -X POST $U/api/default/service_accounts -H "Authorization: $ADMIN" -H 'Content-Type: application/json' \
  -d '{"email":"claude@obs.local","first_name":"claude","last_name":"service"}' | jq -r '.token // empty')
ok "service account token"               '[[ -n $tok ]]'

print "== settings (step 5): merge, then set-token.sh"
mkdir -p $T/home/.claude/hooks
cp $K/hooks/claude-folder-hook.sh $T/home/.claude/hooks/
sed -e "s|PASTE_DEVICE_NAME|test-mbp|" -e "s|127.0.0.1:5080|127.0.0.1:$P|g" \
  $K/claude-settings.example.json > $T/home/.claude/settings.json
S=$T/home/.claude/settings.json
ST=(env HOME=$T/home OO_URL=$U $K/set-token.sh)
before=$(shasum $S)
printf 'claude@obs.local\nnot-the-token\n' | $ST > $T/st-bad.out 2>&1; rc=$?
ok "set-token.sh: a wrong token is refused, settings untouched" '[[ $rc != 0 && $(shasum $S) == $before ]] && grep -q "HTTP 401" $T/st-bad.out || { cat $T/st-bad.out; false }'
printf 'claude@obs.local\n%s\n' "$tok" | $ST > $T/st.out 2>&1; rc=$?
ok "set-token.sh: verified and saved"   '[[ $rc == 0 ]] && grep -q "verified and saved" $T/st.out || { cat $T/st.out; false }'
ok "set-token.sh: token never printed"   '! grep -qF -- "$tok" $T/st.out $T/st-bad.out'
h=$(jq -r .env.OTEL_EXPORTER_OTLP_HEADERS $S)
ok "header has a real space, no %20"     '[[ $h == "Authorization=Basic "* && $h != *%20* ]]'
ok "settings private (600), backup kept" '[[ $(stat -f %Lp $S) == 600 && -f $S.bak ]]'
envv() { jq -r --arg k $1 '.env[$k] // empty' $S; }
# Headers Claude Code sends for one signal: the shared ones, then that
# signal's, each value exactly as written (Claude 2.1.358 doesn't decode %20).
hdrs() { local kv; for kv in ${(s:,:)$(envv OTEL_EXPORTER_OTLP_HEADERS)} ${(s:,:)$(envv OTEL_EXPORTER_OTLP_${1}_HEADERS)}; do print -r -- "-H"; print -r -- "${kv%%=*}: ${kv#*=}"; done; }
send() {  # SIGNAL body
  C -o /dev/null -w '%{http_code}' -X POST "$(envv OTEL_EXPORTER_OTLP_${1}_ENDPOINT)" -H 'Content-Type: application/json' ${(f)"$(hdrs $1)"} -d "$2"
}
NOW=$(( $(date +%s) * 1000000 )); NS=$(( NOW * 1000 ))
q() {  # type sql
  C -X POST "$U/api/default/_search?type=$1" -H "Authorization: $ADMIN" -H 'Content-Type: application/json' \
    -d "{\"query\":{\"sql\":$(print -r -- "$2" | jq -Rs .),\"start_time\":$((NOW-86400000000)),\"end_time\":$((NOW+60000000)),\"from\":0,\"size\":100}}" \
    | jq -c '.hits // {error: (.message // .)}'
}
jq -c '.tabs[].panels[] | {title, type: .queries[0].fields.stream_type, sql: .queries[0].query}' $K/dashboards/ai-spend.json > $T/panels.jsonl
L=(env HOME=$T/home OO_URL=$U $K/lookup.sh)

print "== lookup.sh init on a fresh install (step 6), before any Claude data"
out=$($L init)
ok "init: table and columns created"     '[[ $out == *Saved* && $out == *"columns"* ]] || { print "   $out"; false }'
sleep 4
bad=0
while read -r p; do
  r=$(q $(jq -r .type <<< $p) "$(jq -r .sql <<< $p)")
  [[ $(jq -r type <<< $r) == array ]] || { (( ++bad )); print "   $(jq -r .title <<< $p): $r"; }
done < $T/panels.jsonl
ok "every panel runs with no Claude data yet" '(( bad == 0 ))'
r=$(q logs "$(jq -r '.tabs[].panels[] | select(.title == "Requests in range") | .queries[0].query' $K/dashboards/ai-spend.json)")
ok "the placeholder record counts as nothing" '[[ $(jq -r ".[0].value" <<< $r) == 0 ]]'
res='{"attributes":[{"key":"service.name","value":{"stringValue":"claude-code"}},{"key":"agent.config","value":{"stringValue":"claude"}},{"key":"device","value":{"stringValue":"test-mbp"}}]}'
rec() {  # session repo cost
  local repo=
  [[ -n $2 ]] && repo=",{\"key\":\"vcs.repository.name\",\"value\":{\"stringValue\":\"$2\"}}"
  print -r -- "{\"timeUnixNano\":\"$NS\",\"body\":{\"stringValue\":\"claude_code.api_request\"},\"attributes\":[{\"key\":\"event.name\",\"value\":{\"stringValue\":\"api_request\"}},{\"key\":\"session.id\",\"value\":{\"stringValue\":\"$1\"}},{\"key\":\"model\",\"value\":{\"stringValue\":\"claude-opus-5-5\"}},{\"key\":\"cost_usd\",\"value\":{\"doubleValue\":$3}},{\"key\":\"input_tokens\",\"value\":{\"intValue\":\"5\"}},{\"key\":\"output_tokens\",\"value\":{\"intValue\":\"10\"}},{\"key\":\"cache_read_tokens\",\"value\":{\"intValue\":\"600000\"}},{\"key\":\"cache_creation_tokens\",\"value\":{\"intValue\":\"0\"}},{\"key\":\"context_window_size\",\"value\":{\"intValue\":\"1000000\"}}$repo]}"
}
code=$(send LOGS "{\"resourceLogs\":[{\"resource\":$res,\"scopeLogs\":[{\"logRecords\":[$(rec s1 "" 2.5),$(rec s2 webapp 1.25)]}]}]}")
ok "logs accepted at the logs endpoint ($code)" '[[ $code == 200 ]]'
code=$(send METRICS "{\"resourceMetrics\":[{\"resource\":$res,\"scopeMetrics\":[{\"metrics\":[{\"name\":\"claude_code.cost.usage\",\"unit\":\"USD\",\"sum\":{\"aggregationTemporality\":1,\"isMonotonic\":true,\"dataPoints\":[{\"timeUnixNano\":\"$NS\",\"startTimeUnixNano\":\"$NS\",\"asDouble\":3.75,\"attributes\":[{\"key\":\"model\",\"value\":{\"stringValue\":\"claude-opus-5-5\"}}]}]}}]}]}]}")
ok "metrics accepted ($code)"            '[[ $code == 200 ]]'
code=$(send TRACES "{\"resourceSpans\":[{\"resource\":$res,\"scopeSpans\":[{\"spans\":[{\"traceId\":\"5b8efff798038103d269b633813fc60c\",\"spanId\":\"eee19b7ec3c1b174\",\"name\":\"claude_code.llm_request\",\"kind\":1,\"startTimeUnixNano\":\"$NS\",\"endTimeUnixNano\":\"$((NS+2000000000))\",\"status\":{}}]}]}]}")
ok "traces accepted ($code)"             '[[ $code == 200 ]]'
# The old kit's form, sent as Claude sends it: refused. (Why the README says real space.)
code=$(C -o /dev/null -w '%{http_code}' -X POST "$(envv OTEL_EXPORTER_OTLP_LOGS_ENDPOINT)" -H 'Content-Type: application/json' \
  -H "Authorization: ${${h#*=}/ /%20}" -H 'stream-name: claude' -d '{"resourceLogs":[]}')
ok "a %20 header, sent as is, gets 401 ($code)" '[[ $code == 401 ]]'

print "== folder hook: Claude strips OTEL_*, so only HOME and the event"
print -r -- '{"session_id":"s1","cwd":"/Users/x/work/notes","hook_event_name":"UserPromptSubmit","prompt":"secret text"}' \
  | env -i PATH=/usr/bin:/bin HOME=$T/home CLAUDE_FOLDER_HOOK_SYNC=1 $T/home/.claude/hooks/claude-folder-hook.sh
ok "hook exits 0"                        '[[ $? == 0 ]]'

print "== naming a folder"
ok "lookup.sh add (login read from settings.json)" '[[ $($L add /Users/x/work/notes "Team notes") == *Saved* ]]'
sleep 5
ok "lookup.sh list"                      '[[ $($L list) == "/Users/x/work/notes	Team notes" ]]'
env HOME=$T/home OO_URL=http://127.0.0.1:1 $K/lookup.sh add /tmp/x y >/dev/null 2>&1; rc=$?
ok "lookup.sh add fails (exit $rc) when nothing is saved" '[[ $rc != 0 ]]'
print '{"env":{"OTEL_EXPORTER_OTLP_HEADERS":"Authorization=Basic d3Jvbmc6d3Jvbmc="}}' > $T/home/.claude/settings.local.json
env HOME=$T/home OO_URL=$U $K/lookup.sh add /tmp/x y >/dev/null 2>&1; rc=$?
ok "lookup.sh reads settings.local.json first (its wrong login: exit $rc)" '[[ $rc != 0 ]]'
rm $T/home/.claude/settings.local.json

print "== streams"
streams() { C "$U/api/default/streams?type=$1" -H "Authorization: $ADMIN" | jq -r '[.list[].name] | sort | join(",")'; }
ok "logs in the claude stream"           '[[ $(streams logs) == *claude* ]]'
ok "metric in its own stream, not claude" '[[ $(streams metrics) == *claude_code_cost_usage* && $(streams metrics) != *"claude,"* && $(streams metrics) != claude ]] || { print "   metrics: $(streams metrics)"; false }'
ok "traces in the claude stream"         '[[ $(streams traces) == claude ]]'
r=$(q logs "SELECT agent_config, folder, device FROM \"claude\" WHERE event_name = 'session_folder'")
print "   hook record: $r"
ok "hook record: config and folder from settings.json, no prompt" '[[ $(jq -r ".[0].agent_config" <<< $r) == claude && $(jq -r ".[0].folder" <<< $r) == /Users/x/work/notes && $r != *secret* ]]'

print "== dashboard (step 7) and every panel"
code=$(C -o $T/imp.json -w '%{http_code}' -X POST $U/api/default/dashboards -H "Authorization: $ADMIN" -H 'Content-Type: application/json' --data-binary @$K/dashboards/ai-spend.json)
ok "dashboard imports ($code)"           '[[ $code == 200 ]] || { cat $T/imp.json; false }'
while read -r p; do
  title=$(jq -r .title <<< $p); r=$(q $(jq -r .type <<< $p) "$(jq -r .sql <<< $p)")
  ok "panel runs: $title" '[[ $(jq -r type <<< $r) == array ]] || { print "   $r"; false }'
done < $T/panels.jsonl
r=$(q logs "$(jq -r '.tabs[].panels[] | select(.title == "Project × model") | .queries[0].query' $K/dashboards/ai-spend.json)")
print "   project × model: $r"
ok "lookup names the folder, git repo kept" '[[ $(jq -r "[.[].project] | sort | join(\",\")" <<< $r) == "Team notes,webapp" ]]'
$L remove /Users/x/work/notes > /dev/null; sleep 5
r=$(q logs "$(jq -r '.tabs[].panels[] | select(.title == "Project × model") | .queries[0].query' $K/dashboards/ai-spend.json)")
ok "lookup.sh remove: back to the folder name" '[[ $(jq -r "[.[].project] | sort | join(\",\")" <<< $r) == "notes,webapp" ]] || { print "   $r"; false }'
ok "removed rows are hidden from list"   '[[ -z $($L list) ]]'

print "$pass passed, $fail failed"
(( fail == 0 ))
