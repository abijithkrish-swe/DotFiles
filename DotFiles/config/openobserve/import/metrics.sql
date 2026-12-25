-- SigNoz → OpenObserve: metric points before {before_ns}, with their series'
-- labels, unit and kind. Labels hold resource and point attributes together;
-- SigNoz's own (__name__, __temporality__ …) are dropped later.
--   {series}: which series (on time_series_v4: metric_name, labels)
--   {points}: the same by name, on the samples (s.metric_name), so ClickHouse
--             reads only those parts
--   {skip}:   AND s.metric_name NOT IN (…), metrics already imported
-- oo_signoz_export (history): Claude Code's metrics. oo_lab_export: the
-- personal part (all but SigNoz's own signoz_* span metrics) or work Claude.
-- Kinds: Sum (delta; Claude's and Codex's counters), Gauge, and Histogram,
-- which SigNoz stores as one series per bucket (.bucket with an le label,
-- plus .count and .sum): each point is sent as it is stored.
SELECT
  toString(s.unix_milli * 1000000) AS t,
  s.metric_name AS m,
  s.value AS v,
  ts.s_unit AS u,
  ts.s_type AS ty,
  ts.s_mono AS mono,
  ts.s_temp AS tp,
  ts.s_labels AS l
FROM signoz_metrics.distributed_samples_v4 AS s
INNER JOIN (
  -- s_* aliases: a plain "labels" alias would shadow the column in WHERE
  SELECT fingerprint, any(labels) AS s_labels, any(unit) AS s_unit, any(type) AS s_type,
         any(is_monotonic) AS s_mono, any(temporality) AS s_temp
  FROM signoz_metrics.distributed_time_series_v4
  WHERE {series}
  GROUP BY fingerprint
) AS ts ON s.fingerprint = ts.fingerprint
WHERE {points} {skip}
  AND s.unix_milli < intDiv({before_ns}, 1000000)
