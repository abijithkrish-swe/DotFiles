-- oo: type=logs x=agent,server,tool y=calls
SELECT agent, server, tool, count(*) AS calls FROM (
  SELECT concat('claude-code ', agent_config) AS agent,
    json_get_str(tool_parameters, 'mcp_server_name') AS server,
    json_get_str(tool_parameters, 'mcp_tool_name') AS tool
  FROM "claude" WHERE event_name = 'tool_result' AND tool_name = 'mcp_tool'
  UNION ALL
  SELECT 'codex' AS agent, mcp_server AS server, tool_name AS tool
  FROM "codex" WHERE event_name = 'codex.tool_result' AND mcp_server IS NOT NULL AND mcp_server <> ''
)
GROUP BY agent, server, tool
ORDER BY calls DESC
LIMIT 30
