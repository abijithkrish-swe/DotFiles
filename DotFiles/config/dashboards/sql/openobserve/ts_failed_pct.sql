-- oo: type=traces y=value
-- Runs with an error status (non-zero exit, timeout, blocked).
SELECT round(100.0 * count(*) FILTER (WHERE span_status = 'ERROR') / NULLIF(count(*), 0), 1) AS value
FROM "toolshelf" WHERE operation_name = 'toolshelf.run'
