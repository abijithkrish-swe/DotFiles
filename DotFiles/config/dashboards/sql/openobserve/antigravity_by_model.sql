-- oo: type=logs x=model y=calls,failed,input_tokens,cache_read_tokens,output_tokens,thinking_tokens,p50_ttft_ms,p95_ttft_ms
-- Antigravity CLI model calls and tokens (antigravity.gen_ai.usage; agy sends no
-- metrics and no cost). Models are Antigravity's own IDs.
SELECT
  gen_ai_request_model AS model,
  count(*) AS calls,
  count(*) FILTER (WHERE error_type IS NOT NULL AND error_type <> '') AS failed,
  sum(gen_ai_usage_input_tokens) AS input_tokens,
  sum(gen_ai_usage_cache_read_input_tokens) AS cache_read_tokens,
  sum(gen_ai_usage_output_tokens) AS output_tokens,
  sum(antigravity_usage_thinking_output_tokens) AS thinking_tokens,
  COALESCE(round(approx_percentile_cont(CASE WHEN gen_ai_server_time_to_first_token_ms > 0 THEN CAST(gen_ai_server_time_to_first_token_ms AS DOUBLE) END, 0.5)), 0) AS p50_ttft_ms,
  COALESCE(round(approx_percentile_cont(CASE WHEN gen_ai_server_time_to_first_token_ms > 0 THEN CAST(gen_ai_server_time_to_first_token_ms AS DOUBLE) END, 0.95)), 0) AS p95_ttft_ms
FROM "antigravity"
WHERE event_name = 'antigravity.gen_ai.usage'
GROUP BY model
ORDER BY output_tokens DESC, calls DESC
