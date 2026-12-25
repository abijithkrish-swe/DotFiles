-- oo: type=logs x=tool y=calls,success_pct,p50_ms,p95_ms
SELECT tool, count(*) AS calls,
  round(100.0 * count(*) FILTER (WHERE success = 'true') / count(*), 1) AS success_pct,
  round(approx_percentile_cont(COALESCE(try_cast(duration_ms AS DOUBLE), 0), 0.5)) AS p50_ms,
  round(approx_percentile_cont(COALESCE(try_cast(duration_ms AS DOUBLE), 0), 0.95)) AS p95_ms
FROM (
  SELECT CASE WHEN mcp_server IS NULL OR mcp_server = '' THEN tool_name
              ELSE concat('mcp:', mcp_server, '/', tool_name) END AS tool,
    success, duration_ms
  FROM "codex" WHERE event_name = 'codex.tool_result'
)
GROUP BY tool
ORDER BY calls DESC
LIMIT 25
