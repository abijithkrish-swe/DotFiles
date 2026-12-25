-- oo: type=logs x=project y=requests,p50_context_k,p95_context_k,pct_over_half,cache_hit_pct,cost_usd
-- Projects whose sessions run with the fullest context. A high p95 with a low
-- cache hit is the costliest mix.
SELECT
  COALESCE(NULLIF(vcs_repository_name, ''), '(no repo)') AS project,
  count(*) AS requests,
  round(approx_percentile_cont(CAST((COALESCE(input_tokens, 0) + COALESCE(cache_read_tokens, 0) + COALESCE(cache_creation_tokens, 0)) AS DOUBLE), 0.5) / 1000.0) AS p50_context_k,
  round(approx_percentile_cont(CAST((COALESCE(input_tokens, 0) + COALESCE(cache_read_tokens, 0) + COALESCE(cache_creation_tokens, 0)) AS DOUBLE), 0.95) / 1000.0) AS p95_context_k,
  round(100.0 * count(*) FILTER (WHERE (COALESCE(input_tokens, 0) + COALESCE(cache_read_tokens, 0) + COALESCE(cache_creation_tokens, 0)) > 0.5 * context_window_size) / count(*), 1) AS pct_over_half,
  round(100.0 * sum(COALESCE(cache_read_tokens, 0)) / NULLIF(sum((COALESCE(input_tokens, 0) + COALESCE(cache_read_tokens, 0) + COALESCE(cache_creation_tokens, 0))), 0), 1) AS cache_hit_pct,
  round(sum(cost_usd), 2) AS cost_usd
FROM "claude"
WHERE event_name = 'api_request'
GROUP BY project
ORDER BY requests DESC
LIMIT 30
