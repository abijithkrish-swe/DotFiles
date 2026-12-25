-- oo: type=logs x=kind,error,retry_reason,last_seen_ist y=errors
SELECT
  CASE WHEN event_name = 'antigravity.gen_ai.usage' THEN 'model call' ELSE 'cli' END AS kind,
  error_type AS error,
  NULLIF(antigravity_retry_reason, '') AS retry_reason,
  count(*) AS errors,
  to_char(to_timestamp_micros(max(_timestamp)) + INTERVAL '330 minutes', '%Y-%m-%d %H:%M') AS last_seen_ist
FROM "antigravity"
WHERE error_type IS NOT NULL AND error_type <> ''
  AND event_name IN ('antigravity.error', 'antigravity.gen_ai.usage')
GROUP BY kind, error, retry_reason
ORDER BY errors DESC
