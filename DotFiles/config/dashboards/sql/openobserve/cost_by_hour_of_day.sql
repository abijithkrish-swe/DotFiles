-- oo: type=logs x=hour_ist y=claude_usd,myclaude_usd,claude_requests,myclaude_requests
SELECT
  date_part('hour', to_timestamp_micros(_timestamp) + INTERVAL '330 minutes') AS hour_ist,
  round(sum(CASE WHEN agent_config = 'claude' THEN cost_usd ELSE 0 END), 2) AS claude_usd,
  round(sum(CASE WHEN agent_config = 'myclaude' THEN cost_usd ELSE 0 END), 2) AS myclaude_usd,
  count(*) FILTER (WHERE agent_config = 'claude') AS claude_requests,
  count(*) FILTER (WHERE agent_config = 'myclaude') AS myclaude_requests
FROM "claude"
WHERE event_name = 'api_request'
GROUP BY hour_ist
ORDER BY hour_ist
