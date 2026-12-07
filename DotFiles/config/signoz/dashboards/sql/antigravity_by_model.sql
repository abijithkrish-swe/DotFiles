-- Antigravity CLI: model calls and tokens, from antigravity.gen_ai.usage log
-- events (agy has no metrics). Models are Antigravity's own IDs
-- (e.g. MODEL_PLACEHOLDER_M525), not marketing names.
SELECT
  attributes_string['gen_ai.request.model'] AS model,
  count() AS calls,
  countIf(attributes_string['error.type'] != '') AS failed,
  sum(attributes_number['gen_ai.usage.input_tokens']) AS input_tokens,
  sum(attributes_number['gen_ai.usage.cache_read.input_tokens']) AS cache_read_tokens,
  sum(attributes_number['gen_ai.usage.output_tokens']) AS output_tokens,
  sum(attributes_number['antigravity.usage.thinking_output_tokens']) AS thinking_tokens,
  ifNotFinite(round(quantileIf(0.5)(attributes_number['gen_ai.server.time_to_first_token_ms'], attributes_number['gen_ai.server.time_to_first_token_ms'] > 0)), 0) AS p50_ttft_ms,
  ifNotFinite(round(quantileIf(0.95)(attributes_number['gen_ai.server.time_to_first_token_ms'], attributes_number['gen_ai.server.time_to_first_token_ms'] > 0)), 0) AS p95_ttft_ms
FROM signoz_logs.distributed_logs_v2
WHERE timestamp BETWEEN {{.start_timestamp_nano}} AND {{.end_timestamp_nano}}
  AND ts_bucket_start BETWEEN {{.start_timestamp}} - 1800 AND {{.end_timestamp}}
  AND resources_string['service.name'] = 'antigravity-cli'
  AND attributes_string['event.name'] = 'antigravity.gen_ai.usage'
GROUP BY model
ORDER BY output_tokens DESC, calls DESC
