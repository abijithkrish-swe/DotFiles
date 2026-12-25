-- oo: type=logs x=day breakdown=model y=value
SELECT
  to_char(to_timestamp_micros(_timestamp) + INTERVAL '330 minutes', '%Y-%m-%d') AS day,
  model,
  round(sum(cost_usd), 2) AS value
FROM "claude"
WHERE event_name = 'api_request'
GROUP BY day, model
ORDER BY day
