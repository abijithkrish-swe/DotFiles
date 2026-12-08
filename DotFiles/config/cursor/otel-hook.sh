#!/bin/bash
# Cursor app → SigNoz: one OTLP log record per Cursor hook event.
#
# Cursor (3.32) has no OpenTelemetry export, but it runs hooks from
# ~/.cursor/hooks.json with the event as JSON on stdin (fields read from the
# app's own code, 2026-12-09; its docs site redirected elsewhere). This script
# keeps an allow-list of fields and sends them to the local collector:
#   service.name=cursor, agent.config=cursor, event.name=cursor.<hook>
#   stop:       model, model_id, status (completed|aborted|error), loop_count,
#               input/output/cache_read/cache_write/reasoning tokens,
#               estimated cost (raw_cost_cents, charged_cents)
#   sessionEnd: reason, final_status, duration_ms; subagentStop: type, status,
#               duration, tool calls; tool hooks: just that a tool ran
#   all:        conversation.id, generation.id, project (last folder of the
#               first workspace root), cursor.version
# Never sent: prompt, reply text, attachments, commands, tool output, file
# contents. Prompts are only counted (cursor.beforeSubmitPrompt).
#
# Cursor waits for hooks, so the send runs in the background (1 s timeout) and
# a missing SigNoz never slows Cursor down. Apps start hooks with a minimal
# PATH: jq and curl are found by full path. Deployed to ~/.config/cursor/.
# Docs/Observability.md, "Cursor app".

input=$(cat)
JQ=$(command -v jq || echo /opt/homebrew/bin/jq)
ENDPOINT="${CURSOR_OTEL_ENDPOINT:-http://localhost:4318/v1/logs}"

# The hook's reply: allow everything (an empty object means "no change").
event=$("$JQ" -r '.hook_event_name // "unknown"' <<<"$input" 2>/dev/null)
if [[ "$event" == "beforeSubmitPrompt" ]]; then echo '{"continue": true}'; else echo '{}'; fi

[[ "${CURSOR_OTEL:-on}" == "off" ]] && exit 0

payload=$("$JQ" -c --arg ts "$(date +%s)000000000" '
  def a($k; $v):
    if $v == null or $v == "" then empty
    elif ($v | type) == "number" then
      { key: $k, value: (if ($v | floor) == $v then { intValue: ($v | tostring) } else { doubleValue: $v } end) }
    elif ($v | type) == "boolean" then { key: $k, value: { boolValue: $v } }
    else { key: $k, value: { stringValue: ($v | tostring) } } end;
  . as $e
  | ($e.workspace_roots // [] | .[0] // "" | sub("/$"; "") | split("/") | last) as $project
  | { resourceLogs: [ {
      resource: { attributes: [
        a("service.name"; "cursor"), a("agent.config"; "cursor"),
        a("service.version"; $e.cursor_version) ] },
      scopeLogs: [ {
        scope: { name: "cursor-hooks" },
        logRecords: [ {
          timeUnixNano: $ts,
          body: { stringValue: ("cursor." + ($e.hook_event_name // "unknown")) },
          attributes: [
            a("event.name"; "cursor." + ($e.hook_event_name // "unknown")),
            a("conversation.id"; $e.conversation_id // $e.session_id),
            a("generation.id"; $e.generation_id),
            a("project"; $project),
            a("model"; $e.model), a("model.id"; $e.model_id),
            a("status"; $e.status), a("loop_count"; $e.loop_count),
            a("input_tokens"; $e.input_tokens), a("output_tokens"; $e.output_tokens),
            a("cache_read_tokens"; $e.cache_read_tokens), a("cache_write_tokens"; $e.cache_write_tokens),
            a("reasoning_tokens"; $e.reasoning_tokens),
            a("raw_cost_cents"; $e.estimated_cost.raw_cost_cents),
            a("charged_cents"; $e.estimated_cost.charged_cents),
            a("cost_source"; $e.estimated_cost.source),
            a("reason"; $e.reason), a("final_status"; $e.final_status),
            a("duration_ms"; $e.duration_ms), a("is_background_agent"; $e.is_background_agent),
            a("subagent_type"; $e.subagent_type), a("tool_call_count"; $e.tool_call_count),
            a("composer_mode"; $e.composer_mode),
            a("tool_name"; $e.tool_name // $e.server_name)
          ] } ] } ] } ] }
' <<<"$input" 2>/dev/null) || exit 0

( /usr/bin/curl -s -o /dev/null --noproxy '*' -m 1 -H 'Content-Type: application/json' \
    --data-binary "$payload" "$ENDPOINT" >/dev/null 2>&1 & ) >/dev/null 2>&1
exit 0
