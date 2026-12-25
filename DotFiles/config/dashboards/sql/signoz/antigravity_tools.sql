-- Antigravity CLI tool calls (antigravity.tool.execution events): which tools,
-- how often, how many didn't finish, how long. MCP tools appear by their name.
SELECT
  attributes_string['gen_ai.tool.name'] AS tool,
  count() AS calls,
  countIf(attributes_string['antigravity.step.status'] != 'CORTEX_STEP_STATUS_DONE') AS not_done,
  round(quantile(0.5)(attributes_number['antigravity.duration_ms'])) AS p50_ms,
  round(quantile(0.95)(attributes_number['antigravity.duration_ms'])) AS p95_ms,
  uniqExact(attributes_string['gen_ai.conversation.id']) AS conversations
FROM signoz_logs.distributed_logs_v2
WHERE timestamp BETWEEN {{.start_timestamp_nano}} AND {{.end_timestamp_nano}}
  AND ts_bucket_start BETWEEN {{.start_timestamp}} - 1800 AND {{.end_timestamp}}
  AND resources_string['service.name'] = 'antigravity-cli'
  AND attributes_string['event.name'] = 'antigravity.tool.execution'
GROUP BY tool
ORDER BY calls DESC
LIMIT 25
