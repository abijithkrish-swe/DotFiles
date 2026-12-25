-- oo: type=traces x=tool y=asked_you,rejected,minutes_waiting,p50_s,p95_s,longest_min
-- Tools that stopped to ask you: how often, how long (each wait capped at 10 min
-- in minutes_waiting; longest_min is uncapped). Candidates for an allow rule.
-- Claude Code before 2.1.346 sent no tool name on this span.
SELECT
  COALESCE(NULLIF(tool_name, ''), '(older Claude: no name)') AS tool,
  count(*) AS asked_you,
  count(*) FILTER (WHERE decision = 'reject') AS rejected,
  round(sum(LEAST(duration, 600000000)) / 60000000.0, 1) AS minutes_waiting,
  round(approx_percentile_cont(CAST(duration AS DOUBLE), 0.5) / 1000000.0, 1) AS p50_s,
  round(approx_percentile_cont(CAST(duration AS DOUBLE), 0.95) / 1000000.0, 1) AS p95_s,
  round(max(duration) / 60000000.0, 1) AS longest_min
FROM "claude"
WHERE operation_name = 'claude_code.tool.blocked_on_user' AND source LIKE 'user%'
GROUP BY COALESCE(NULLIF(tool_name, ''), '(older Claude: no name)')
ORDER BY minutes_waiting DESC
LIMIT 30
