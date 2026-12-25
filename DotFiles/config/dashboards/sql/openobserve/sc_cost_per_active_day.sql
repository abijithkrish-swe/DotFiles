-- oo: type=logs y=value
-- Average Claude Code cost per IST day with any request, in the range.
SELECT round(sum(cost_usd) / NULLIF(count(DISTINCT to_char(to_timestamp_micros(_timestamp) + INTERVAL '330 minutes', '%Y-%m-%d')), 0), 2) AS value
FROM "claude"
WHERE event_name = 'api_request'
