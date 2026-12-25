-- oo: type=logs y=value
SELECT sum(cost_usd) AS value
FROM "claude"
WHERE event_name = 'api_request'
