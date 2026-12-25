-- oo: type=logs x=tool,agent_config,decision,decided_by y=times
-- Claude Code fills `decision` and `source` (decision_type/_source stay empty).
SELECT tool_name AS tool, agent_config, decision, source AS decided_by, count(*) AS times
FROM "claude"
WHERE event_name = 'tool_decision'
GROUP BY tool, agent_config, decision, decided_by
ORDER BY times DESC
LIMIT 30
