#!/bin/zsh -f
# 64-openobserve.zsh with the real binaries, on spare ports, in a throwaway
# folder: first run (admin + collector token), token rotation, the collector's
# per-agent routing through run.sh, plists. launchd itself isn't exercised.
# Run through toolshelf: tools {"openobserve": "", "otelcol": ""}
#   zsh -f tests/openobserve/setup-test.zsh
R=${0:A:h}/../..
T=${TMPDIR:-/tmp}/oo-setup-test; rm -rf $T; mkdir -p $T/cfg
cp $R/DotFiles/config/openobserve/* $T/cfg/
export OO_CFG=$T/cfg OO_DATA_DIR=$T/data OO_STATE=$T/state OO_AUTH_FILE=$T/secrets/ingest \
       OO_LAUNCH_DIR=$T/launch OO_HTTP_PORT=25180 OO_GRPC_PORT=25181
export OBS_OTLP_GRPC_PORT=24417 OBS_OTLP_HTTP_PORT=24418 NO_PROXY=127.0.0.1,localhost
# The manifest isn't loaded here: the binaries come from toolshelf's PATH.
components_resolve() { local b=${${1/openobserve/openobserve}/otelcol/otelcol-contrib}; CM_BIN_DIR=${commands[$b]:h}; [[ -n $CM_BIN_DIR ]]; }
source $R/DotFiles/zsh.d/64-openobserve.zsh
pass=0 fail=0
ok()  { if eval "$2"; then (( ++pass )); print "ok   $1"; else (( ++fail )); print "FAIL $1"; fi; }
C=(curl -sS --noproxy '*' -m 10)
ingest() {  # auth stream → http code
  $C -o /dev/null -w '%{http_code}' -X POST "$(_oo_url)/api/default/$2/_json" -H "Authorization: $1" \
     -H 'Content-Type: application/json' -d '[{"t":1}]'
}

print "== password rules"
ok "good password"      '_oo_password_ok "Abcdef1!"'
ok "too short"          '! _oo_password_ok "Ab1!"'
ok "no upper"           '! _oo_password_ok "abcdefg1!"'
ok "no special"         '! _oo_password_ok "Abcdefg12"'

print "== first run"
_oo_bins
ok "binaries found"     '[[ -x $OO_BIN && -x $OC_BIN ]]'
OO_ADMIN_EMAIL=admin@example.com OO_ADMIN_PW='Test#Pass123'
OO_ADMIN_AUTH="Basic $(_oo_b64 admin@example.com:Test#Pass123)"
_oo_first_run > $T/first.out 2>&1
ok "first run succeeded"        '[[ $? == 0 ]] || { cat $T/first.out; tail -20 $OO_STATE/openobserve.log; false }'
ok "password not kept in shell" '[[ -z ${OO_ADMIN_PW:-} ]]'
ok "token file written"         '[[ -s $OO_AUTH_FILE ]]'
ok "token file mode 600"        '[[ $(stat -f %Lp $OO_AUTH_FILE) == 600 ]]'
ok "token file is a Basic header" '[[ $(<$OO_AUTH_FILE) == "Basic "* ]]'
ok "OpenObserve stopped after"  '! _oo_healthy'
ok "data dir created"           '[[ -n $(command ls -A $OO_DATA_DIR) ]]'

print "== second start: no root login needed, token rotates"
( exec /bin/sh $OO_CFG/run.sh openobserve $OO_BIN ) > $T/oo2.log 2>&1 &
OPID=$!
_oo_wait_healthy 60
ok "starts again without root env" '_oo_healthy'
OLD=$(<$OO_AUTH_FILE)
ok "old token ingests"          '[[ $(ingest "$OLD" t1) == 200 ]]'
_oo_ingest_login > $T/rot.out 2>&1
ok "rotation succeeded"         '[[ $? == 0 ]] || { cat $T/rot.out; false }'
NEW=$(<$OO_AUTH_FILE)
ok "token changed"              '[[ $NEW != $OLD ]]'
ok "new token ingests"          '[[ $(ingest "$NEW" t2) == 200 ]]'
ok "old token refused"          '[[ $(ingest "$OLD" t3) == 401 ]]'
ok "wrong admin password refused" '! OO_ADMIN_AUTH="Basic $(_oo_b64 admin@example.com:nope)" _oo_ingest_login >/dev/null 2>&1'

print "== toolshelf's key for agents: a separate service account"
export OO_AGENT_KEY_FILE=$T/toolshelf/openobserve-agents
_oo_agent_login > $T/ag.out 2>&1
ok "agent key created"            '[[ $? == 0 && -s $OO_AGENT_KEY_FILE ]] || { cat $T/ag.out; false }'
ok "agent key mode 600"           '[[ $(stat -f %Lp $OO_AGENT_KEY_FILE) == 600 ]]'
AG=$(<$OO_AGENT_KEY_FILE)
ok "differs from the collector's" '[[ $AG != $(<$OO_AUTH_FILE) ]]'
ok "agent key works"              '[[ $(ingest "$AG" t4) == 200 ]]'
_oo_agent_login >/dev/null 2>&1
ok "renewing it…"                 '[[ $(<$OO_AGENT_KEY_FILE) != $AG ]]'
ok "…leaves the collector's working" '[[ $(ingest "$(<$OO_AUTH_FILE)" t5) == 200 ]]'
ok "two service accounts"         '[[ $(curl -sS --noproxy "*" "$(_oo_url)/api/default/service_accounts" -H "Authorization: $OO_ADMIN_AUTH" | jq "(.data // .) | length") == 2 ]]'

print "== collector through run.sh: per-agent streams"
OO_URL=$(_oo_url)/api/default /bin/sh $OO_CFG/run.sh collector $OC_BIN > $T/oc.log 2>&1 &
CPID=$!
for i in {1..30}; do $C -o /dev/null -X POST http://127.0.0.1:$OBS_OTLP_HTTP_PORT/v1/logs -H 'Content-Type: application/json' -d '{}' 2>/dev/null && break; sleep 1; done
NS=$(( $(date +%s) * 1000000000 ))
for svc in claude-code codex_cli_rs cursor antigravity-cli toolshelf mystery; do
  $C -o /dev/null -X POST http://127.0.0.1:$OBS_OTLP_HTTP_PORT/v1/logs -H 'Content-Type: application/json' -d "{\"resourceLogs\":[{\"resource\":{\"attributes\":[{\"key\":\"service.name\",\"value\":{\"stringValue\":\"$svc\"}}]},\"scopeLogs\":[{\"logRecords\":[{\"timeUnixNano\":\"$NS\",\"body\":{\"stringValue\":\"hello $svc\"}}]}]}]}"
done
$C -o /dev/null -X POST http://127.0.0.1:$OBS_OTLP_HTTP_PORT/v1/logs -H 'Content-Type: application/json' -d "{\"resourceLogs\":[{\"resource\":{\"attributes\":[{\"key\":\"service.name\",\"value\":{\"stringValue\":\"cursor\"}},{\"key\":\"device\",\"value\":{\"stringValue\":\"own-name\"}}]},\"scopeLogs\":[{\"logRecords\":[{\"timeUnixNano\":\"$NS\",\"body\":{\"stringValue\":\"named\"}}]}]}]}"
sleep 6
devs=$($C -X POST "$(_oo_url)/api/default/_search?type=logs" -H "Authorization: $OO_ADMIN_AUTH" -H 'Content-Type: application/json' \
  -d "{\"query\":{\"sql\":\"SELECT body, device FROM \\\"cursor\\\"\",\"start_time\":$(( NS/1000 - 60000000 )),\"end_time\":$(( NS/1000 + 60000000 )),\"from\":0,\"size\":10}}" \
  | jq -r '[.hits[] | "\(.body)=\(.device)"] | sort | join(" ")')
print "   devices: $devs"
ok "device stamped from the host name" '[[ $devs == *"hello cursor=$(scutil --get LocalHostName 2>/dev/null || hostname -s)"* ]]'
ok "an app's own device is kept"       '[[ $devs == *"named=own-name"* ]]'
streams=$($C "$(_oo_url)/api/default/streams?type=logs" -H "Authorization: $OO_ADMIN_AUTH" | jq -r '[.list[].name] | sort | join(" ")')
print "   streams: $streams"
for s in claude codex cursor antigravity toolshelf other; do ok "stream $s" '[[ " $streams " == *" $s "* ]]'; done
ok "collector logged no export errors" '! grep -q -i "error" $T/oc.log || { grep -i error $T/oc.log | head -3; false }'
kill $CPID 2>/dev/null

print "== collector without a token file"
OO_AUTH_FILE=$T/none /bin/sh $OO_CFG/run.sh collector $OC_BIN > $T/oc2.log 2>&1
ok "exits 78 with a hint" '[[ $? == 78 ]] && grep -q oo_setup $T/oc2.log'

print "== plists"
mkdir -p $OO_LAUNCH_DIR
_oo_plist $OO_LABEL_OO openobserve $OO_BIN > $OO_LAUNCH_DIR/a.plist
_oo_plist $OO_LABEL_OC collector $OC_BIN > $OO_LAUNCH_DIR/b.plist
ok "openobserve plist valid" 'plutil -lint -s $OO_LAUNCH_DIR/a.plist'
ok "collector plist valid"   'plutil -lint -s $OO_LAUNCH_DIR/b.plist'
ok "collector logs to collector.log" 'grep -q collector.log $OO_LAUNCH_DIR/b.plist'

kill $OPID 2>/dev/null; wait 2>/dev/null
print "\n$pass passed, $fail failed"
(( fail == 0 ))
