#!/bin/zsh -f
# History import: rows shaped like SigNoz's ClickHouse export (JSONEachRow)
# → to-otlp.jq → _oo_batch → oo_import into a throwaway OpenObserve, then
# check they land like live data (streams per agent, columns, types, device,
# span events, delta metrics, rollups). The docker export itself isn't run.
# Run through toolshelf: tools {"openobserve": ""}
#   zsh -f tests/openobserve/import-test.zsh
R=${0:A:h}/../..
T=${TMPDIR:-/tmp}/oo-import-test; rm -rf $T; mkdir -p $T/cfg $T/imp/batches
cp -R $R/DotFiles/config/openobserve/* $T/cfg/
export OO_CFG=$T/cfg OO_DATA_DIR=$T/data OO_STATE=$T/state OO_AUTH_FILE=$T/auth OO_HTTP_PORT=25680 OO_GRPC_PORT=25681 NO_PROXY=127.0.0.1
source $R/DotFiles/zsh.d/64-openobserve.zsh
pass=0 fail=0
ok() { if eval "$2"; then (( ++pass )); print "ok   $1"; else (( ++fail )); print "FAIL $1"; fi; }
NS=$(( ($(date +%s) - 3 * 86400) * 1000000000 ))   # three days ago
JQ=(jq -c -r --arg device testmac -f $T/cfg/import/to-otlp.jq)

# --- fixtures (as clickhouse-client prints them) ---
cat > $T/logs.ndjson <<EOF
{"t":"$NS","body":"claude_code.api_request","st":"","sn":0,"tid":"","sid":"","scn":"com.anthropic.claude_code.events","scv":"2.1.358","s":{"agent.config":"claude","event.name":"api_request","model":"claude-opus-5-5","session.id":"s1"},"n":{"cost_usd":0.101,"input_tokens":1200,"output_tokens":300},"b":{"anthropic.custom_base_url":false},"r":{"agent.config":"claude","service.name":"claude-code","os.type":"darwin"}}
{"t":"$((NS+1000))","body":"claude_code.api_request","st":"","sn":0,"tid":"","sid":"","scn":"com.anthropic.claude_code.events","scv":"2.1.358","s":{"agent.config":"myclaude","event.name":"api_request","model":"claude-haiku-5-5","session.id":"s2"},"n":{"cost_usd":0,"input_tokens":50,"output_tokens":5},"b":{},"r":{"agent.config":"myclaude","service.name":"claude-code"}}
{"t":"$((NS+2000))","body":"codex.sse_event","st":"INFO","sn":9,"tid":"088c93820926af52a817b4452f00d008","sid":"50a9942fc3725f3e","scn":"codex_otel","scv":"","s":{"event.name":"codex.sse_event","event.kind":"response.completed","input_token_count":"300"},"n":{"cached_token_count":100},"b":{},"r":{"service.name":"codex-app-server"}}
{"t":"$((NS+3000))","body":"cursor.stop","st":"","sn":0,"tid":"","sid":"","scn":"","scv":"","s":{"event.name":"cursor.stop","status":"error"},"n":{"raw_cost_cents":12.5},"b":{},"r":{"service.name":"cursor","device":"other-laptop"}}
EOF
cat > $T/traces.ndjson <<EOF
{"t":"$NS","e":"$((NS+26695000000))","tid":"39e241b9ee812188bc6374f45eaf880a","sid":"13d29045b918fba6","pid":"c7c7f312a00a130d","tst":"","fl":257,"name":"claude_code.llm_request","k":1,"sc":0,"sm":"","s":{"model":"claude-opus-5-5"},"n":{"cost_usd":0.151,"attempt":1},"b":{},"r":{"agent.config":"myclaude","service.name":"claude-code"},"ev":["{\"name\":\"gen_ai.request.attempt\",\"timeUnixNano\":$((NS+5000)),\"attributeMap\":{\"attempt\":\"1\"}}"],"scn":"com.anthropic.claude_code.tracing","scv":"1.0.0"}
{"t":"$((NS+10))","e":"$((NS+2000000010))","tid":"5b8efff798038103d269b633813fc60c","sid":"eee19b7ec3c1b174","pid":"","tst":"","fl":0,"name":"run","k":1,"sc":2,"sm":"exit 1","s":{"toolshelf.program":"mvn"},"n":{"toolshelf.exit_code":1},"b":{},"r":{"service.name":"toolshelf"},"ev":[],"scn":"toolshelf","scv":""}
EOF
cat > $T/metrics.ndjson <<EOF
{"t":"$NS","m":"claude_code.cost.usage","v":0.000991,"u":"USD","l":"{\"__name__\":\"claude_code.cost.usage\",\"__scope.name__\":\"com.anthropic.claude_code\",\"__scope.version__\":\"2.1.332\",\"__temporality__\":\"Delta\",\"agent.config\":\"myclaude\",\"model\":\"claude-haiku-5-5\",\"service.name\":\"claude-code\",\"session.id\":\"s9\"}"}
{"t":"$NS","m":"claude_code.token.usage","v":1523,"u":"tokens","l":"{\"__name__\":\"claude_code.token.usage\",\"__temporality__\":\"Delta\",\"agent.config\":\"claude\",\"type\":\"input\",\"model\":\"claude-opus-5-5\",\"service.name\":\"claude-code\"}"}
{"t":"$NS","m":"claude_code.active_time.total","v":42.5,"u":"s","l":"{\"__name__\":\"claude_code.active_time.total\",\"__temporality__\":\"Delta\",\"agent.config\":\"myclaude\",\"type\":\"cli\",\"service.name\":\"claude-code\"}"}
{"t":"$NS","m":"claude_code.lines_of_code.count","v":17,"u":"","l":"{\"__name__\":\"claude_code.lines_of_code.count\",\"__temporality__\":\"Delta\",\"agent.config\":\"claude\",\"type\":\"added\",\"service.name\":\"claude-code\"}"}
{"t":"$NS","m":"exec_server_connections_active","v":3,"u":"","ty":"Gauge","mono":false,"tp":"Unspecified","l":"{\"__name__\":\"exec_server_connections_active\",\"service.name\":\"codex-exec-server\"}"}
{"t":"$NS","m":"codex.app_server.codex_home.size_bytes.bucket","v":2,"u":"By","ty":"Histogram","mono":true,"tp":"Delta","l":"{\"__name__\":\"codex.app_server.codex_home.size_bytes.bucket\",\"__temporality__\":\"Delta\",\"le\":\"1048576\",\"service.name\":\"codex-app-server\"}"}
{"t":"$NS","m":"codex.thread.started","v":5,"u":"","ty":"Sum","mono":true,"tp":"Cumulative","l":"{\"__name__\":\"codex.thread.started\",\"service.name\":\"codex-app-server\"}"}
EOF
DAY=$(( ($(date +%s) - 30 * 86400) / 86400 * 86400 * 1000000 ))
cat > $T/rollups.ndjson <<EOF
{"rollup":"usage","_timestamp":$DAY,"day_ist":"2026-11-25","agent":"claude","model":"claude-opus-5-5","cost_usd":0.633,"input_tokens":528,"sessions":3}
EOF

print "== convert and batch"
OO_IMPORT_BATCH=2
for k in logs traces metrics; do
  local -A wrap=(logs resourceLogs traces resourceSpans metrics resourceMetrics)
  n=$($JQ --arg kind $k < $T/$k.ndjson | _oo_batch $k $wrap[$k] $T/imp/batches)
  ok "$k: all rows converted ($n)" "[[ $n == $(wc -l < $T/$k.ndjson | tr -d ' ') ]]"
done
n=$(awk '{print "rollup_daily\t" $0}' $T/rollups.ndjson | _oo_batch json-usage rows $T/imp/batches)
for f in $T/imp/batches/json-*.json(N); do print -rn -- "[${${$(<$f)#\{\"rows\":\[}%\]\}}]" > $f.new && mv $f.new $f; done
print "   files: $(command ls $T/imp/batches | tr '\n' ' ')"
ok "logs split per agent"          '[[ -f $T/imp/batches/logs-claude-0001.json && -f $T/imp/batches/logs-codex-0001.json && -f $T/imp/batches/logs-cursor-0001.json ]]'
ok "batches hold at most 2"        '[[ $(jq ".resourceLogs | length" $T/imp/batches/logs-claude-0001.json) == 2 ]]'
ok "every batch is valid JSON"     'for f in $T/imp/batches/*.json; do jq empty $f || return 1; done'
ok "metrics wrapped as resourceMetrics" '[[ $(jq -r "keys[0]" $T/imp/batches/metrics---0001.json) == resourceMetrics ]]'
ok "rollups are a JSON array"      '[[ $(jq -r type $T/imp/batches/json-usage-rollup_daily-0001.json) == array ]]'
ok "an app's own device kept"      'jq -e ".resourceLogs[0].resource.attributes[] | select(.key==\"device\" and .value.stringValue==\"other-laptop\")" $T/imp/batches/logs-cursor-0001.json >/dev/null'

print "== import into a throwaway OpenObserve"
( export ZO_ROOT_USER_EMAIL=a@example.com ZO_ROOT_USER_PASSWORD='Test#Pass123'; exec sh $T/cfg/run.sh openobserve ${commands[openobserve]} ) > $T/oo.log 2>&1 &
PID=$!
_oo_wait_healthy 60
print -n "Basic $(_oo_b64 'a@example.com:Test#Pass123')" > $OO_AUTH_FILE
oo_import $T/imp > $T/imp.out 2>&1
ok "oo_import succeeded"           '[[ $? == 0 ]] || { cat $T/imp.out; false }'
ok "all batches moved to done/"    '[[ -z $(command ls $T/imp/batches) ]]'
ok "a second run has nothing to do" 'oo_import $T/imp | grep -q "nothing left"'
sleep 4
A=(-H "Authorization: $(<$OO_AUTH_FILE)" -H 'Content-Type: application/json')
q() { curl -sS --noproxy '*' -m 15 -X POST "$(_oo_url)/api/default/_search?type=$1" "${A[@]}" \
  -d "{\"query\":{\"sql\":$(print -r -- "$2" | jq -Rs .),\"start_time\":$(( (NS/1000) - 40*86400*1000000 )),\"end_time\":$(( $(date +%s) * 1000000 )),\"from\":0,\"size\":50}}" | jq -c '.hits // .'; }
r=$(q logs 'SELECT agent_config, model, cost_usd, input_tokens, session_id, device, event_name, anthropic_custom_base_url FROM "claude" ORDER BY _timestamp')
print "   claude: $r"
ok "claude rows, columns like live"     '[[ $(jq length <<< $r) == 2 && $(jq -r ".[0].agent_config" <<< $r) == claude && $(jq -r ".[0].session_id" <<< $r) == s1 ]]'
ok "cost numeric, tokens whole"         '[[ $(jq -r ".[0].cost_usd" <<< $r) == 0.101 && $(jq -r ".[0].input_tokens" <<< $r) == 1200 ]]'
ok "device stamped"                     '[[ $(jq -r ".[0].device" <<< $r) == testmac ]]'
ok "original time kept (3 days ago)"    '[[ $(q logs "SELECT min(_timestamp) AS t FROM \"claude\"" | jq ".[0].t") == $(( NS / 1000 )) ]]'
r=$(q logs 'SELECT event_kind, input_token_count, cached_token_count, trace_id FROM "codex"')
ok "codex row with trace id"            '[[ $(jq -r ".[0].event_kind" <<< $r) == response.completed && $(jq -r ".[0].trace_id" <<< $r) == 088c93820926af52a817b4452f00d008 ]]'
r=$(q traces 'SELECT operation_name, duration, events, service_agent_config, cost_usd FROM "claude"')
print "   trace: ${r[1,300]}"
ok "span with duration and event"       '[[ $(jq -r ".[0].operation_name" <<< $r) == claude_code.llm_request && $(jq -r ".[0].events" <<< $r) == *gen_ai.request.attempt* ]]'
ok "resource attrs prefixed like live"  '[[ $(jq -r ".[0].service_agent_config" <<< $r) == myclaude ]]'
r=$(q traces 'SELECT span_status, toolshelf_program FROM "toolshelf"')
ok "toolshelf span with error status"   '[[ $(jq -r ".[0].span_status" <<< $r) == ERROR && $(jq -r ".[0].toolshelf_program" <<< $r) == mvn ]]'
r=$(q metrics 'SELECT value, agent_config, model, aggregation_temporality, device FROM "claude_code_cost_usage"')
print "   metric: $r"
ok "cost metric, delta, labels"         '[[ $(jq -r ".[0].value" <<< $r) == 0.000991 && $(jq -r ".[0].aggregation_temporality" <<< $r) == *DELTA && $(jq -r ".[0].agent_config" <<< $r) == myclaude ]]'
ok "token metric"                       '[[ $(q metrics "SELECT value, type FROM \"claude_code_token_usage\"" | jq -r ".[0].type") == input ]]'
ok "active time metric (seconds)"       '[[ $(q metrics "SELECT value, type, agent_config FROM \"claude_code_active_time_total\"" | jq -r ".[0] | \"\(.value) \(.type) \(.agent_config)\"") == "42.5 cli myclaude" ]]'
r=$(q metrics 'SELECT value, type FROM "claude_code_lines_of_code_count"')
print "   lines: $r"
ok "lines of code metric (no unit)"     '[[ $(jq -r ".[0].value" <<< $r) == 17* ]]'
r=$(q metrics 'SELECT * FROM "exec_server_connections_active"')
print "   gauge: $r"
ok "gauge stays a gauge (no temporality)" '[[ $(jq -r ".[0].value" <<< $r) == 3* && $(jq -r ".[0] | has(\"aggregation_temporality\")" <<< $r) == false ]]'
r=$(q metrics 'SELECT value, le FROM "codex_app_server_codex_home_size_bytes_bucket"')
print "   histogram bucket: $r"
ok "histogram bucket with its le label"  '[[ $(jq -r ".[0].value" <<< $r) == 2* && $(jq -r ".[0].le" <<< $r) == 1048576 ]]'
r=$(q metrics 'SELECT value, aggregation_temporality FROM "codex_thread_started"')
ok "cumulative counter stays cumulative" '[[ $(jq -r ".[0].aggregation_temporality" <<< $r) == *CUMULATIVE* ]] || { print "   $r"; false }'
r=$(q logs 'SELECT rollup, day_ist, cost_usd FROM "rollup_daily"')
ok "rollup row"                         '[[ $(jq -r ".[0].day_ist" <<< $r) == 2026-11-25 && $(jq -r ".[0].cost_usd" <<< $r) == 0.633 ]]'

print "== oo_lab_export (a fake docker answers from the fixtures)"
# Personal = rows the SQL keeps with "AND NOT (work)", work = with "AND work";
# the fake checks the filled SQL for that and answers with the matching rows.
_obs_docker_ok() { true }; _obs_running() { true }
docker() {
  local sql; sql=$(cat)
  [[ $sql == *'{'(where|series|points|skip|before_ns)'}'* ]] && { print -u2 "unfilled placeholder"; return 1; }
  local f
  case $sql in *distributed_logs_v2*) f=logs ;; *signoz_index_v3*) f=traces ;; *samples_v4*) f=metrics ;; esac
  if [[ $sql == *"NOT ("* ]]; then
    grep -v '"agent.config\\*":\\*"claude\\*"' $T/$f.ndjson | grep -v '"agent.config":"claude"' || true
  else
    grep -e '"agent.config":"claude"' -e '\\"agent.config\\":\\"claude\\"' $T/$f.ndjson || true
  fi
}
oo_lab_export $T/lab > $T/lab.out 2>&1; rc=$?
sed 's/^/   /' $T/lab.out
ok "oo_lab_export succeeded"            '[[ $rc == 0 ]]'
ok "two archives that read back"        'tar -tzf $T/lab/personal.tar.gz | grep -q "personal/batches/logs-codex" && tar -tzf $T/lab/work-claude.tar.gz | grep -q "work-claude/batches/logs-claude"'
ok "work part: only agent.config=claude" '! cat $T/lab/work-claude/batches/*.json | grep -q "myclaude\|codex\|cursor"'
ok "personal part: no work Claude"      '! cat $T/lab/personal/batches/*.json | grep -q "\"stringValue\":\"claude\"}"'
ok "counts add up to the fixtures"      '[[ $(( $(grep -h "^logs=" $T/lab/*/EXPORT_INFO | cut -d= -f2 | paste -sd+ - | bc) )) == 4 ]]'
ok "the rm command for raw folders"     'grep -q "rm -rf .*lab/personal .*lab/work-claude" $T/lab.out'
ok "no AppleDouble files in archives"   '! tar -tzf $T/lab/personal.tar.gz | grep -q "/\._"'
ok "a second run refuses the same dir"  '! oo_lab_export $T/lab >/dev/null 2>&1'

kill $PID 2>/dev/null; wait 2>/dev/null
print "\n$pass passed, $fail failed"
(( fail == 0 ))
