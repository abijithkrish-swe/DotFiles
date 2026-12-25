-- Cursor app agent turns by model, from cursor.stop hook events
-- (DotFiles/config/cursor/otel-hook.sh). est_cost_usd = Cursor's own list-price
-- estimate (raw_cost_cents); charged_usd = what it says it charged.
SELECT
  attributes_string['model'] AS model,
  count() AS turns,
  countIf(attributes_string['status'] = 'error') AS errors,
  countIf(attributes_string['status'] = 'aborted') AS aborted,
  sum(attributes_number['input_tokens']) AS input_tokens,
  sum(attributes_number['cache_read_tokens']) AS cache_read_tokens,
  sum(attributes_number['output_tokens']) AS output_tokens,
  round(sum(attributes_number['raw_cost_cents']) / 100, 2) AS est_cost_usd,
  round(sum(attributes_number['charged_cents']) / 100, 2) AS charged_usd
FROM signoz_logs.distributed_logs_v2
WHERE timestamp BETWEEN {{.start_timestamp_nano}} AND {{.end_timestamp_nano}}
  AND ts_bucket_start BETWEEN {{.start_timestamp}} - 1800 AND {{.end_timestamp}}
  AND resources_string['service.name'] = 'cursor'
  AND attributes_string['event.name'] = 'cursor.stop'
GROUP BY model
ORDER BY turns DESC
