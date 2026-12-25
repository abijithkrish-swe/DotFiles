-- oo: type=logs x=model y=requests,p50_context_k,p95_context_k,max_context_k,pct_over_half,pct_over_80
-- Context per request = input + cache read + cache write tokens: everything the
-- model read. pct_over_half / pct_over_80 = share of requests above 50% / 80%
-- of the model's context window (context_window_size).
SELECT
  model,
  count(*) AS requests,
  round(approx_percentile_cont(CAST((COALESCE(input_tokens, 0) + COALESCE(cache_read_tokens, 0) + COALESCE(cache_creation_tokens, 0)) AS DOUBLE), 0.5) / 1000.0) AS p50_context_k,
  round(approx_percentile_cont(CAST((COALESCE(input_tokens, 0) + COALESCE(cache_read_tokens, 0) + COALESCE(cache_creation_tokens, 0)) AS DOUBLE), 0.95) / 1000.0) AS p95_context_k,
  round(max((COALESCE(input_tokens, 0) + COALESCE(cache_read_tokens, 0) + COALESCE(cache_creation_tokens, 0))) / 1000.0) AS max_context_k,
  round(100.0 * count(*) FILTER (WHERE (COALESCE(input_tokens, 0) + COALESCE(cache_read_tokens, 0) + COALESCE(cache_creation_tokens, 0)) > 0.5 * context_window_size) / count(*), 1) AS pct_over_half,
  round(100.0 * count(*) FILTER (WHERE (COALESCE(input_tokens, 0) + COALESCE(cache_read_tokens, 0) + COALESCE(cache_creation_tokens, 0)) > 0.8 * context_window_size) / count(*), 1) AS pct_over_80
FROM "claude"
WHERE event_name = 'api_request'
GROUP BY model
ORDER BY requests DESC
