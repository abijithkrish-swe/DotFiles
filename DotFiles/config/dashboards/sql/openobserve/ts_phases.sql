-- oo: type=traces x=phase y=spans,p50_ms,p95_ms,error_pct
SELECT
  operation_name AS phase,
  count(*) AS spans,
  round(approx_percentile_cont(CAST(duration AS DOUBLE), 0.5) / 1000.0, 1) AS p50_ms,
  round(approx_percentile_cont(CAST(duration AS DOUBLE), 0.95) / 1000.0, 1) AS p95_ms,
  round(100.0 * count(*) FILTER (WHERE span_status = 'ERROR') / count(*), 1) AS error_pct
FROM "toolshelf"
GROUP BY phase
ORDER BY p95_ms DESC
