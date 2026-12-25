-- oo: type=traces y=value
-- duration is in microseconds; shown in ms.
SELECT round(approx_percentile_cont(CAST(duration AS DOUBLE), 0.95) / 1000.0) AS value
FROM "toolshelf" WHERE operation_name = 'toolshelf.run'
