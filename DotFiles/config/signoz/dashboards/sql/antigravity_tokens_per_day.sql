-- Antigravity CLI tokens per IST day, by type (input, cache read, output, thinking).
SELECT ts, type, value FROM (
  SELECT
    toStartOfDay(fromUnixTimestamp64Nano(timestamp), 'Asia/Kolkata') AS ts,
    sum(attributes_number['gen_ai.usage.input_tokens']) AS input,
    sum(attributes_number['gen_ai.usage.cache_read.input_tokens']) AS cache_read,
    sum(attributes_number['gen_ai.usage.output_tokens']) AS output,
    sum(attributes_number['antigravity.usage.thinking_output_tokens']) AS thinking
  FROM signoz_logs.distributed_logs_v2
  WHERE timestamp BETWEEN {{.start_timestamp_nano}} AND {{.end_timestamp_nano}}
    AND ts_bucket_start BETWEEN {{.start_timestamp}} - 1800 AND {{.end_timestamp}}
    AND resources_string['service.name'] = 'antigravity-cli'
    AND attributes_string['event.name'] = 'antigravity.gen_ai.usage'
  GROUP BY ts
)
ARRAY JOIN ['input', 'cache_read', 'output', 'thinking'] AS type,
           [input, cache_read, output, thinking] AS value
ORDER BY ts
