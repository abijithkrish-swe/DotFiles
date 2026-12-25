-- Antigravity CLI errors: antigravity.error events plus failed model calls
-- (antigravity.gen_ai.usage with an error.type, e.g. quota exhausted).
SELECT
  if(attributes_string['event.name'] = 'antigravity.gen_ai.usage', 'model call', 'cli') AS kind,
  attributes_string['error.type'] AS error,
  nullIf(attributes_string['antigravity.retry_reason'], '') AS retry_reason,
  count() AS count,
  formatDateTime(toTimeZone(fromUnixTimestamp64Nano(max(timestamp)), 'Asia/Kolkata'), '%Y-%m-%d %H:%i') AS last_seen_ist
FROM signoz_logs.distributed_logs_v2
WHERE timestamp BETWEEN {{.start_timestamp_nano}} AND {{.end_timestamp_nano}}
  AND ts_bucket_start BETWEEN {{.start_timestamp}} - 1800 AND {{.end_timestamp}}
  AND resources_string['service.name'] = 'antigravity-cli'
  AND attributes_string['error.type'] != ''
  AND attributes_string['event.name'] IN ('antigravity.error', 'antigravity.gen_ai.usage')
GROUP BY kind, error, retry_reason
ORDER BY count DESC
