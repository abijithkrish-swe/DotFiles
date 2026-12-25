-- oo: type=metrics x=ts breakdown=agent_config y=value
-- claude_code.cost.usage (delta sums): cost per interval by config.
SELECT histogram(_timestamp) AS ts, agent_config, sum(value) AS value
FROM "claude_code_cost_usage"
GROUP BY ts, agent_config
ORDER BY ts
