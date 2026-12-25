-- oo: type=logs x=ts breakdown=agent y=value
SELECT ts, agent, sum(n) AS value FROM (
  SELECT histogram(_timestamp, '1 hour') AS ts, agent_config AS agent, count(*) AS n
  FROM "claude" WHERE event_name = 'tool_result' GROUP BY ts, agent
  UNION ALL
  SELECT histogram(_timestamp, '1 hour') AS ts, 'codex' AS agent, count(*) AS n
  FROM "codex" WHERE event_name = 'codex.tool_result' GROUP BY ts
)
GROUP BY ts, agent
ORDER BY ts
