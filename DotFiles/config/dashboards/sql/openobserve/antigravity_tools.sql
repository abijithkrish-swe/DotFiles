-- oo: type=logs x=tool y=calls,not_done,p50_ms,p95_ms,conversations
SELECT
  gen_ai_tool_name AS tool,
  count(*) AS calls,
  count(*) FILTER (WHERE antigravity_step_status <> 'CORTEX_STEP_STATUS_DONE') AS not_done,
  round(approx_percentile_cont(CAST(antigravity_duration_ms AS DOUBLE), 0.5)) AS p50_ms,
  round(approx_percentile_cont(CAST(antigravity_duration_ms AS DOUBLE), 0.95)) AS p95_ms,
  count(DISTINCT gen_ai_conversation_id) AS conversations
FROM "antigravity"
WHERE event_name = 'antigravity.tool.execution'
GROUP BY tool
ORDER BY calls DESC
LIMIT 25
