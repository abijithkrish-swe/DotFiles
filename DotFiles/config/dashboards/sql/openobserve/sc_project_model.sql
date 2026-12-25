-- oo: type=logs x=project,model y=requests,cost_usd,usd_per_request,pct_of_spend,output_tokens,cache_hit_pct,p50_context_k
-- Where the money goes: per project and model. Project = the git repo
-- Claude reports (vcs.repository.name); folders without a remote show as (no repo).
SELECT project, model, requests, cost_usd,
  round(cost_usd / NULLIF(requests, 0), 3) AS usd_per_request,
  round(100.0 * cost_usd / NULLIF(sum(cost_usd) OVER (), 0), 1) AS pct_of_spend,
  output_tokens, cache_hit_pct, p50_context_k
FROM (
  SELECT
    COALESCE(NULLIF(vcs_repository_name, ''), '(no repo)') AS project,
    model,
    count(*) AS requests,
    round(sum(cost_usd), 2) AS cost_usd,
    sum(output_tokens) AS output_tokens,
    round(100.0 * sum(COALESCE(cache_read_tokens, 0)) / NULLIF(sum((COALESCE(input_tokens, 0) + COALESCE(cache_read_tokens, 0) + COALESCE(cache_creation_tokens, 0))), 0), 1) AS cache_hit_pct,
    round(approx_percentile_cont(CAST((COALESCE(input_tokens, 0) + COALESCE(cache_read_tokens, 0) + COALESCE(cache_creation_tokens, 0)) AS DOUBLE), 0.5) / 1000.0) AS p50_context_k
  FROM "claude"
  WHERE event_name = 'api_request'
  GROUP BY project, model
)
ORDER BY cost_usd DESC
LIMIT 50
