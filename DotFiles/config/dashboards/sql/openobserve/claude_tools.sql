-- oo: type=logs x=tool,agent_config y=calls,success_pct,p50_ms,p95_ms
-- bash:<program>: the first word of the command after leading `cd X &&` and
-- VAR=value assignments, without its folder. mcp:<server>/<tool> for MCP calls.
SELECT tool, agent_config, count(*) AS calls,
  round(100.0 * count(*) FILTER (WHERE success = 'true') / count(*), 1) AS success_pct,
  round(approx_percentile_cont(try_cast(duration_ms AS DOUBLE), 0.5)) AS p50_ms,
  round(approx_percentile_cont(try_cast(duration_ms AS DOUBLE), 0.95)) AS p95_ms
FROM (
  SELECT agent_config, success, duration_ms,
    CASE
      WHEN tool_name = 'mcp_tool' THEN concat('mcp:', json_get_str(tool_parameters, 'mcp_server_name'), '/', json_get_str(tool_parameters, 'mcp_tool_name'))
      WHEN tool_name = 'Bash' THEN concat('bash:', regexp_replace(split_part(
        regexp_replace(regexp_replace(json_get_str(tool_parameters, 'full_command'),
          '^(\s*cd\s+\S+\s*(&&|;)\s*)+', ''), '^\s*(\w+=\S*\s+)*', ''), ' ', 1), '^.*/', ''))
      ELSE tool_name
    END AS tool
  FROM "claude"
  WHERE event_name = 'tool_result'
)
GROUP BY tool, agent_config
ORDER BY calls DESC
LIMIT 40
