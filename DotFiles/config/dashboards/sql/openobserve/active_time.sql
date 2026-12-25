-- oo: type=metrics x=ts breakdown=series y=value
-- claude_code.active_time.total (seconds, delta): user = you typing, cli = Claude working.
SELECT histogram(_timestamp) AS ts, concat(agent_config, ' · ', type) AS series, sum(value) AS value
FROM "claude_code_active_time_total"
GROUP BY ts, series
ORDER BY ts
