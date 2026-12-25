-- oo: type=logs x=step y=steps,not_done,p50_ms,p95_ms
SELECT
  regexp_replace(antigravity_step_type, '^CORTEX_STEP_TYPE_', '') AS step,
  count(*) AS steps,
  count(*) FILTER (WHERE antigravity_step_status <> 'CORTEX_STEP_STATUS_DONE') AS not_done,
  round(approx_percentile_cont(CAST(antigravity_duration_ms AS DOUBLE), 0.5)) AS p50_ms,
  round(approx_percentile_cont(CAST(antigravity_duration_ms AS DOUBLE), 0.95)) AS p95_ms
FROM "antigravity"
WHERE event_name = 'antigravity.step.completed'
GROUP BY step
ORDER BY steps DESC
LIMIT 25
