-- SigNoz → OpenObserve history: every log record before the cutoff.
-- {before_ns}: nanoseconds; OpenObserve already has everything from then on.
SELECT
  toString(timestamp) AS t,
  body,
  severity_text AS st,
  severity_number AS sn,
  trace_id AS tid,
  span_id AS sid,
  scope_name AS scn,
  scope_version AS scv,
  attributes_string AS s,
  attributes_number AS n,
  attributes_bool AS b,
  resources_string AS r
FROM signoz_logs.distributed_logs_v2
WHERE timestamp < {before_ns}
