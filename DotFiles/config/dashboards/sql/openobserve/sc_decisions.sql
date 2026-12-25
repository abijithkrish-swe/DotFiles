-- oo: type=traces x=decided_by,decision y=tool_calls,pct,p50_s,p95_s
-- Who decided each tool call: config rules (and auto mode), hooks, or you.
-- The higher the share not decided by you, the fewer interruptions.
SELECT
  source AS decided_by,
  decision,
  count(*) AS tool_calls,
  round(100.0 * count(*) / sum(count(*)) OVER (), 1) AS pct,
  round(approx_percentile_cont(CAST(duration AS DOUBLE), 0.5) / 1000000.0, 2) AS p50_s,
  round(approx_percentile_cont(CAST(duration AS DOUBLE), 0.95) / 1000000.0, 1) AS p95_s
FROM "claude"
WHERE operation_name = 'claude_code.tool.blocked_on_user'
GROUP BY source, decision
ORDER BY tool_calls DESC
