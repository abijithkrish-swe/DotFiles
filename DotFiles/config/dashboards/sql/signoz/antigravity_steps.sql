-- Antigravity CLI agent steps (tool calls, edits, user input …), from
-- antigravity.step.completed events: how often, how many didn't finish, how long.
SELECT
  replaceRegexpOne(attributes_string['antigravity.step.type'], '^CORTEX_STEP_TYPE_', '') AS step,
  count() AS steps,
  countIf(attributes_string['antigravity.step.status'] != 'CORTEX_STEP_STATUS_DONE') AS not_done,
  round(quantile(0.5)(attributes_number['antigravity.duration_ms'])) AS p50_ms,
  round(quantile(0.95)(attributes_number['antigravity.duration_ms'])) AS p95_ms
FROM signoz_logs.distributed_logs_v2
WHERE timestamp BETWEEN {{.start_timestamp_nano}} AND {{.end_timestamp_nano}}
  AND ts_bucket_start BETWEEN {{.start_timestamp}} - 1800 AND {{.end_timestamp}}
  AND resources_string['service.name'] = 'antigravity-cli'
  AND attributes_string['event.name'] = 'antigravity.step.completed'
GROUP BY step
ORDER BY steps DESC
LIMIT 25
