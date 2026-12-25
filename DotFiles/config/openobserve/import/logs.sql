-- SigNoz → OpenObserve: every log record before {before_ns} (nanoseconds).
-- {where}: more conditions (AND …), filled by the caller:
--   oo_signoz_export (history): none
--   oo_lab_export: the personal or the work-Claude part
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
WHERE timestamp < {before_ns} {where}
