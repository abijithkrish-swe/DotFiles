-- SigNoz → OpenObserve history: every Claude Code metric before the cutoff
-- (cost, tokens, active time, lines of code, edit decisions, commits,
-- sessions, pull requests). All are delta sums, so every point stands alone.
-- Labels hold resource and point attributes together; SigNoz's own
-- (__name__, __temporality__ …) are dropped later. {skip} leaves out metrics
-- already imported (oo_signoz_export --skip-metric NAME).
SELECT
  toString(s.unix_milli * 1000000) AS t,
  s.metric_name AS m,
  s.value AS v,
  ts.unit AS u,
  ts.labels AS l
FROM signoz_metrics.distributed_samples_v4 AS s
INNER JOIN (
  SELECT fingerprint, any(labels) AS labels, any(unit) AS unit
  FROM signoz_metrics.distributed_time_series_v4
  WHERE metric_name LIKE 'claude_code.%'
  GROUP BY fingerprint
) AS ts ON s.fingerprint = ts.fingerprint
WHERE s.metric_name LIKE 'claude_code.%' {skip}
  AND s.unix_milli < intDiv({before_ns}, 1000000)
