-- oo: type=logs x=day y=p50_context_k,p95_context_k
SELECT
  to_char(to_timestamp_micros(_timestamp) + INTERVAL '330 minutes', '%Y-%m-%d') AS day,
  round(approx_percentile_cont(CAST((COALESCE(input_tokens, 0) + COALESCE(cache_read_tokens, 0) + COALESCE(cache_creation_tokens, 0)) AS DOUBLE), 0.5) / 1000.0) AS p50_context_k,
  round(approx_percentile_cont(CAST((COALESCE(input_tokens, 0) + COALESCE(cache_read_tokens, 0) + COALESCE(cache_creation_tokens, 0)) AS DOUBLE), 0.95) / 1000.0) AS p95_context_k
FROM "claude"
WHERE event_name = 'api_request'
GROUP BY day
ORDER BY day
