-- oo: type=metrics x=ts breakdown=series y=value
-- claude_code.token.usage (delta sums) by type and config.
SELECT histogram(_timestamp) AS ts, concat(type, ' · ', agent_config) AS series, sum(value) AS value
FROM "claude_code_token_usage"
GROUP BY ts, series
ORDER BY ts
