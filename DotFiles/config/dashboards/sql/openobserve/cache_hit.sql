-- oo: type=logs x=agent_config y=cache_read,uncached_input,output,cache_hit_pct
SELECT agent_config, cache_read, uncached_input, output,
  round(100.0 * cache_read / NULLIF(cache_read + uncached_input, 0), 1) AS cache_hit_pct
FROM (
  SELECT agent_config,
    sum(COALESCE(cache_read_tokens, 0)) AS cache_read,
    sum(COALESCE(input_tokens, 0) + COALESCE(cache_creation_tokens, 0)) AS uncached_input,
    sum(COALESCE(output_tokens, 0)) AS output
  FROM "claude"
  WHERE event_name = 'api_request'
  GROUP BY agent_config
)
