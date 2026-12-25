-- SigNoz → OpenObserve: spans before {before_ns}. {where} (AND …):
--   oo_signoz_export (history): only the services the dashboards use; Codex's
--     app server (2.9M internal spans) stays out of the Mac's OpenObserve
--   oo_lab_export: the personal or the work-Claude part
SELECT
  toString(toUnixTimestamp64Nano(timestamp)) AS t,
  toString(toUnixTimestamp64Nano(timestamp) + duration_nano) AS e,
  trace_id AS tid,
  span_id AS sid,
  parent_span_id AS pid,
  trace_state AS tst,
  flags AS fl,
  name,
  kind AS k,
  status_code AS sc,
  status_message AS sm,
  attributes_string AS s,
  attributes_number AS n,
  attributes_bool AS b,
  resources_string AS r,
  events AS ev,
  scope.name AS scn,
  scope.version AS scv
FROM signoz_traces.distributed_signoz_index_v3
WHERE timestamp < fromUnixTimestamp64Nano({before_ns}) {where}
