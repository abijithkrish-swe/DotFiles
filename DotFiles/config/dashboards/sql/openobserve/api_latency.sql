-- oo: type=logs x=model y=requests,p50_ms,p95_ms,p50_ttft_ms,p95_ttft_ms
-- duration_ms is stored as text (tool_result sends it as a string), so it's cast.
SELECT
  model,
  count(*) AS requests,
  round(approx_percentile_cont(try_cast(duration_ms AS DOUBLE), 0.5)) AS p50_ms,
  round(approx_percentile_cont(try_cast(duration_ms AS DOUBLE), 0.95)) AS p95_ms,
  round(approx_percentile_cont(CAST(ttft_ms AS DOUBLE), 0.5)) AS p50_ttft_ms,
  round(approx_percentile_cont(CAST(ttft_ms AS DOUBLE), 0.95)) AS p95_ttft_ms
FROM "claude"
WHERE event_name = 'api_request'
GROUP BY model
ORDER BY requests DESC
