#!/bin/bash
# Claude Code hook (SessionStart, UserPromptSubmit): one OTLP log record with
# the folder the session runs in, so dashboards can name a project when the
# folder has no git remote (Claude's own telemetry sends only the repo name).
#
#   service.name=claude-code (+ OTEL_RESOURCE_ATTRIBUTES, e.g. agent.config)
#   event.name=session_folder, session.id, folder, hook (the hook event)
#
# Sent on every prompt, not only at session start: dashboards read records in
# their time range, and a long session would otherwise lose its folder.
# Never sent: the prompt or anything else from the event.
#
# Where to: Claude Code's own OpenTelemetry settings, read from the config's
# settings.json (Claude strips OTEL_* from hooks; docs, "Monitoring").
#   OTEL_EXPORTER_OTLP_LOGS_ENDPOINT: the full logs URL, used as is. Else
#   OTEL_EXPORTER_OTLP_ENDPOINT + /v1/logs, where gRPC on :4317 becomes
#   OTLP/HTTP on :4318 (a collector serves both).
#   OTEL_EXPORTER_OTLP_HEADERS, then OTEL_EXPORTER_OTLP_LOGS_HEADERS (k=v,k=v;
#   the logs value wins for the same key), the way Claude merges them: e.g.
#   Authorization for all signals, stream-name only for logs. Write a real
#   space ("Authorization=Basic …"): Claude Code 2.1.358 sends %20 as is, so
#   the server refuses it (this hook would still decode it, and look fine).
#   Headers reach curl on stdin (-K -), so the login isn't in the process list.
#   CLAUDE_FOLDER_OTEL_ENDPOINT overrides the logs URL. CLAUDE_FOLDER_OTEL=off
#   turns the hook off.
# Prints nothing: UserPromptSubmit output would be added to Claude's context.
# The send runs in the background (2 s timeout), so a stopped collector never
# slows Claude down. Docs/Observability.md, "Project names".

input=$(cat)
[[ "${CLAUDE_FOLDER_OTEL:-on}" == "off" ]] && exit 0
JQ=$(command -v jq || { [[ -x /usr/bin/jq ]] && echo /usr/bin/jq; } || echo /opt/homebrew/bin/jq)
[[ -x "$JQ" ]] || exit 0

# Claude Code doesn't pass its settings' env block to hooks (seen 2026-12-26:
# no agent.config). Read what's missing from this config's settings.json:
# $CLAUDE_CONFIG_DIR (a second Claude config) or ~/.claude; settings.local.json wins.
cfg_dir=${CLAUDE_CONFIG_DIR:-$HOME/.claude}
for v in OTEL_RESOURCE_ATTRIBUTES OTEL_EXPORTER_OTLP_ENDPOINT OTEL_EXPORTER_OTLP_PROTOCOL OTEL_EXPORTER_OTLP_HEADERS \
         OTEL_EXPORTER_OTLP_LOGS_ENDPOINT OTEL_EXPORTER_OTLP_LOGS_HEADERS; do
  [[ -n "${!v:-}" ]] && continue
  for f in "$cfg_dir/settings.local.json" "$cfg_dir/settings.json"; do
    [[ -r "$f" ]] || continue
    val=$("$JQ" -r --arg k "$v" '.env[$k] // empty' "$f" 2>/dev/null)
    if [[ -n "$val" ]]; then export "$v=$val"; break; fi
  done
done

url=${CLAUDE_FOLDER_OTEL_ENDPOINT:-${OTEL_EXPORTER_OTLP_LOGS_ENDPOINT:-}}
if [[ -z "$url" ]]; then
  base=${OTEL_EXPORTER_OTLP_ENDPOINT:-http://127.0.0.1:4318}
  base=${base%/}
  if [[ "${OTEL_EXPORTER_OTLP_PROTOCOL:-http/protobuf}" == grpc ]]; then base=${base/%:4317/:4318}; fi
  url="$base/v1/logs"
fi

# Shared headers first, then logs-only ones; a logs key replaces a shared one.
# (macOS /bin/bash is 3.2: no associative arrays.) They're collected as curl
# config lines (header = "K: V") and passed on stdin, not as arguments.
hcfg='header = "Content-Type: application/json"'$'\n'
logs_keys=","
IFS=',' read -r -a lpairs <<<"${OTEL_EXPORTER_OTLP_LOGS_HEADERS:-}"
for kv in "${lpairs[@]}"; do [[ "$kv" == *=* ]] && logs_keys+="$(tr 'A-Z' 'a-z' <<<"${kv%%=*}" | tr -d ' '),"; done
IFS=',' read -r -a gpairs <<<"${OTEL_EXPORTER_OTLP_HEADERS:-}"
add_header() {  # k=v [skip-if-in-logs]
  local kv=$1 k v
  [[ "$kv" == *=* ]] || return 0
  k=$(tr -d ' ' <<<"${kv%%=*}"); v=${kv#*=}
  if [[ -n "${2:-}" && "$logs_keys" == *",$(tr 'A-Z' 'a-z' <<<"$k"),"* ]]; then return 0; fi
  v=${v//%20/ }; v=${v//\\/\\\\}; v=${v//\"/\\\"}   # curl config quoting
  hcfg+="header = \"$k: $v\""$'\n'
}
for kv in "${gpairs[@]}"; do add_header "$kv" skip; done
for kv in "${lpairs[@]}"; do add_header "$kv"; done

payload=$("$JQ" -c --arg ts "$(date +%s)000000000" --arg res "${OTEL_RESOURCE_ATTRIBUTES:-}" '
  def s($k; $v): { key: $k, value: { stringValue: ($v | tostring) } };
  select((.session_id // "") != "" and (.cwd // "") != "")
  | { resourceLogs: [ {
      resource: { attributes: (
        [ s("service.name"; "claude-code") ] +
        [ $res | split(",")[] | select(contains("=")) | (index("=")) as $i
          | s(.[:$i] | gsub(" "; ""); .[$i+1:]) | select(.key != "service.name") ]) },
      scopeLogs: [ {
        scope: { name: "claude-folder-hook" },
        logRecords: [ {
          timeUnixNano: $ts,
          body: { stringValue: "claude_code.session_folder" },
          attributes: [
            s("event.name"; "session_folder"),
            s("session.id"; .session_id),
            s("folder"; .cwd | sub("/+$"; "")),
            s("hook"; .hook_event_name // "")
          ] } ] } ] } ] }
' <<<"$input" 2>/dev/null)
[[ -n "$payload" ]] || exit 0

send() { printf '%s' "$hcfg" | /usr/bin/curl -K - -s -o /dev/null --noproxy '*' -m 2 --data-binary "$payload" "$url" >/dev/null 2>&1; }
if [[ -n "${CLAUDE_FOLDER_HOOK_SYNC:-}" ]]; then send; else ( send & ) >/dev/null 2>&1; fi
exit 0
