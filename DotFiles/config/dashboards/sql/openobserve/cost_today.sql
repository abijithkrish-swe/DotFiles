-- oo: type=logs y=value
-- Claude Code cost since midnight IST (inside the dashboard's time range).
SELECT sum(cost_usd) AS value
FROM "claude"
WHERE event_name = 'api_request'
  AND _timestamp >= to_unixtime(date_trunc('day', now() + INTERVAL '330 minutes') - INTERVAL '330 minutes') * 1000000
