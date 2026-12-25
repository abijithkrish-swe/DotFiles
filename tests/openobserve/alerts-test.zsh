#!/bin/zsh -f
# oo_alerts against a throwaway OpenObserve, with a local listener in place of
# Telegram: template + destination, test message, all alerts loaded (and
# reloaded = updated, not duplicated), data that trips them, and the messages
# that arrive (valid JSON for Telegram, the rows filled in).
# Takes ~2-3 minutes (alerts run every minute or five).
# Run through toolshelf: tools {"openobserve": "", "python": ""}
#   zsh -f tests/openobserve/alerts-test.zsh
R=${0:A:h}/../..
T=${TMPDIR:-/tmp}/oo-alerts-test; rm -rf $T; mkdir -p $T/cfg
cp -R $R/DotFiles/config/openobserve/* $T/cfg/
print 'ZO_SSRF_ALLOW_LOOPBACK=true' >> $T/cfg/openobserve.env   # the listener is on 127.0.0.1
export OO_CFG=$T/cfg OO_DATA_DIR=$T/data OO_STATE=$T/state OO_AUTH_FILE=$T/auth OO_HTTP_PORT=25687 OO_GRPC_PORT=25688 NO_PROXY=127.0.0.1
source $R/DotFiles/zsh.d/64-openobserve.zsh
pass=0 fail=0
ok() { if eval "$2"; then (( ++pass )); print "ok   $1"; else (( ++fail )); print "FAIL $1"; fi; }

# The listener: one line per POST body.
LP=25699
cat > $T/listen.py <<'EOF'
import http.server, sys
out = sys.argv[2]
class H(http.server.BaseHTTPRequestHandler):
    def do_POST(self):
        body = self.rfile.read(int(self.headers.get("Content-Length") or 0)).decode("utf-8", "replace")
        with open(out, "a") as f:
            f.write(self.path + "\t" + body.replace("\n", "\\n") + "\n")
        self.send_response(200); self.send_header("Content-Type", "application/json"); self.end_headers()
        self.wfile.write(b'{"ok":true}')
    def log_message(self, *a): pass
http.server.HTTPServer(("127.0.0.1", int(sys.argv[1])), H).serve_forever()
EOF
python3 $T/listen.py $LP $T/got.txt &
LPID=$!
( export ZO_ROOT_USER_EMAIL=a@example.com ZO_ROOT_USER_PASSWORD='Test#Pass123'; exec sh $T/cfg/run.sh openobserve ${commands[openobserve]} ) > $T/oo.log 2>&1 &
PID=$!
trap "kill $PID $LPID 2>/dev/null; wait $PID $LPID 2>/dev/null" EXIT
_oo_wait_healthy 60 || { print "FAIL OpenObserve didn't start"; tail -20 $T/oo.log; exit 1; }
AUTH="Basic $(_oo_b64 'a@example.com:Test#Pass123')"
print -n "$AUTH" > $OO_AUTH_FILE
U=$(_oo_url)
NOW=$(( $(date +%s) * 1000000 ))
J=(-H "Authorization: $AUTH" -H 'Content-Type: application/json')

print "== data that trips every alert (as the live streams hold it)"
ing() { curl -sS --noproxy '*' -X POST "$U/api/default/$1/_json" "${J[@]}" -d "$2" | jq -r '.status[0].failed // "?"'; }
ing claude "[
 {\"_timestamp\":$((NOW-60000000)),\"event_name\":\"api_request\",\"agent_config\":\"claude\",\"cost_usd\":61.5,\"session_id\":\"s1\"},
 {\"_timestamp\":$((NOW-50000000)),\"event_name\":\"api_request\",\"agent_config\":\"myclaude\",\"cost_usd\":1.0,\"session_id\":\"s2\"},
 {\"_timestamp\":$((NOW-40000000)),\"event_name\":\"api_error\",\"agent_config\":\"myclaude\",\"error\":\"This request would exceed your account's rate limit. Please try again later.\"}]" >/dev/null
ing codex "[{\"_timestamp\":$((NOW-30000000)),\"event_name\":\"codex.sse_event\",\"error_message\":\"You’ve hit your usage limit. Try again at 7:56 PM.\"}]" >/dev/null
ing cursor "[{\"_timestamp\":$((NOW-30000000)),\"event_name\":\"cursor.stop\",\"status\":\"error\"}]" >/dev/null
ing antigravity "[{\"_timestamp\":$((NOW-30000000)),\"event_name\":\"antigravity.gen_ai.usage\",\"error_type\":\"generator_error\"}]" >/dev/null
ing toolshelf "$(jq -nc --argjson t $((NOW-20000000)) --arg s 'Guide mode ended: 2 overridden, 1 install (undo: brew uninstall jq) "quoted"' \
  '[{_timestamp: $t, event_name: "toolshelf.guide_report", summary: $s}, {_timestamp: $t, event_name: "toolshelf.blocked"}]')" >/dev/null
spans=$(for i in {1..11}; do print -n "{\"traceId\":\"$(printf '%032x' $i)\",\"spanId\":\"$(printf '%016x' $i)\",\"name\":\"toolshelf.run\",\"kind\":1,\"startTimeUnixNano\":\"$(( (NOW-10000000) * 1000 ))\",\"endTimeUnixNano\":\"$(( (NOW-9000000) * 1000 ))\",\"status\":{\"code\":2}}"; (( i < 11 )) && print -n ,; done)
curl -sS --noproxy '*' -o /dev/null -X POST "$U/api/default/v1/traces" "${J[@]}" -H 'stream-name: toolshelf' \
  -d "{\"resourceSpans\":[{\"resource\":{\"attributes\":[{\"key\":\"service.name\",\"value\":{\"stringValue\":\"toolshelf\"}},{\"key\":\"agent.client\",\"value\":{\"stringValue\":\"claude-code\"}}]},\"scopeSpans\":[{\"spans\":[$spans]}]}]}"
sleep 4

print "== alert files"
# Silence shorter than the window re-sends the same event every check
# (alerts-test once sent its test message 5 times).
short=$(for f in $R/DotFiles/config/openobserve/alerts/*.json; do [[ $f == *.template.json ]] && continue
  jq -r 'select(.trigger_condition.silence < .trigger_condition.period) | .name' $f; done)
ok "silence covers the window (one event, one message)" '[[ -z $short ]] || { print "   $short"; false }'

print "== oo_alerts setup / test / load"
OO_TELEGRAM_URL="http://127.0.0.1:$LP/botTESTTOKEN/sendMessage?chat_id=42" oo_alerts setup > $T/setup.out 2>&1
ok "setup: template and destination"    'grep -q "template telegram" $T/setup.out && grep -q "destination Telegram" $T/setup.out || { cat $T/setup.out; false }'
oo_alerts load > $T/load.out 2>&1
ok "load: all 9 created"                '[[ $(grep -c "^  ok" $T/load.out) == 9 ]] || { cat $T/load.out; false }'
oo_alerts load > $T/load2.out 2>&1
ok "load again: updated, no duplicates" '[[ $(grep -c "^  ok" $T/load2.out) == 9 && $(oo_alerts list | wc -l | tr -d " ") == 9 ]] || { cat $T/load2.out; oo_alerts list; false }'
oo_alerts test > $T/test.out 2>&1
ok "test: marker event accepted"        'grep -q "test event sent" $T/test.out || { cat $T/test.out; false }'
r=$(curl -sS --noproxy '*' "$U/api/v2/default/alerts" "${J[@]}" | jq -r '.list[]? | select(.name == "rate-limit-hit") | (.alert_id // .id)')
r=$(curl -sS --noproxy '*' "$U/api/v2/default/alerts/$r" "${J[@]}" | jq -c '.trigger_condition | {period, frequency, frequency_type, silence}')
print "   stored trigger: $r"
ok "stored: every minute, 60-min window" '[[ $(jq -r .period <<< $r) == 60 ]] && [[ $(jq -r .frequency <<< $r) == (1|60) ]]'

print "== waiting for the alerts to fire (up to 6 minutes)"
want=(daily-cost rate-limit-hit codex-usage-limit cursor-turn-error antigravity-model-failed blocked-command toolshelf-failures guide-mode-report "Test from oo_alerts")
for i in {1..72}; do
  n=0; for w in $want; do grep -qF "$w" $T/got.txt 2>/dev/null && (( ++n )); done
  (( n == $#want )) && break
  sleep 5
done
print "   fired: $n of $#want after $(( i * 5 )) s"
for w in $want; do ok "fired: $w" 'grep -qF "$w" $T/got.txt'; done
badjson() { local p b; while IFS=$'\t' read -r p b; do print -r -- "$b" | jq -e '.text | length > 0' >/dev/null 2>&1 || print -r -- "   bad: $b"; done < $T/got.txt; }
ok "every message is valid JSON with text" '[[ -z "$(badjson)" ]] || { badjson; false }'
ok "sent to the destination URL, chat id kept" '! grep -qv "^/botTESTTOKEN/sendMessage?chat_id=42	" $T/got.txt'
ok "rows filled in: config and cost"    'grep -q "claude: \$61.5 today" $T/got.txt'
ok "rows filled in: rate limit config"  'grep -q "myclaude hit its rate limit" $T/got.txt'
ok "rows filled in: failures by client" 'grep -q "11 failed toolshelf runs from claude-code" $T/got.txt'
g=$(grep 'Guide mode ended' $T/got.txt | cut -f2 | jq -r .text 2>/dev/null)
print -r "   guide text as Telegram shows it: $g"
ok "quotes in a summary arrive clean (curly, no backslashes)" '[[ $g == *"jq) ”quoted”" ]]'
ok "myclaude under budget: not reported" '! grep -q "myclaude: \\$" $T/got.txt'
print "   messages:"; cut -f2 $T/got.txt | cut -c1-160 | sed 's/^/     /'

print "$pass passed, $fail failed"
(( fail == 0 ))
