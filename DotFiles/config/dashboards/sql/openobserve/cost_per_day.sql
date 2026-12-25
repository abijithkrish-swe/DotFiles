-- oo: type=logs x=day breakdown=agent_config y=value
SELECT
  to_char(to_timestamp_micros(_timestamp) + INTERVAL '330 minutes', '%Y-%m-%d') AS day,
  agent_config,
  sum(cost_usd) AS value
FROM "claude"
WHERE event_name = 'api_request'
GROUP BY day, agent_config
ORDER BY day
