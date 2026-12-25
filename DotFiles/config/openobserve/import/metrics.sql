-- SigNoz → OpenObserve history: Claude Code's cost and token metrics before
-- the cutoff (they start 9 days before the logs do). Both are delta sums, so
-- every point stands alone. Labels hold resource and point attributes
-- together; SigNoz's own (__name__, __temporality__ …) are dropped later.
SELECT
  toString(s.unix_milli * 1000000) AS t,
  s.metric_name AS m,
  s.value AS v,
  ts.labels AS l
FROM signoz_metrics.distributed_samples_v4 AS s
INNER JOIN (
  SELECT fingerprint, any(labels) AS labels
  FROM signoz_metrics.distributed_time_series_v4
  WHERE metric_name IN ('claude_code.cost.usage', 'claude_code.token.usage')
  GROUP BY fingerprint
) AS ts ON s.fingerprint = ts.fingerprint
WHERE s.metric_name IN ('claude_code.cost.usage', 'claude_code.token.usage')
  AND s.unix_milli < intDiv({before_ns}, 1000000)
