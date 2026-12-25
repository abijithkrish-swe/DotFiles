-- oo: type=traces x=ts breakdown=phase y=value
SELECT histogram(_timestamp, '1 hour') AS ts, operation_name AS phase,
  approx_percentile_cont(CAST(duration AS DOUBLE), 0.95) / 1000.0 AS value
FROM "toolshelf"
GROUP BY ts, phase
ORDER BY ts
