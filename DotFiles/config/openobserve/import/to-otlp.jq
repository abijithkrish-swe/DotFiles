# SigNoz export rows (logs.sql, traces.sql, metrics.sql; JSONEachRow) → one
# OTLP/JSON resource entry per line, prefixed by its stream and a tab:
#   claude<TAB>{"resource":…,"scopeLogs":[…]}
# 64-openobserve.zsh batches the lines and oo_import sends them to
# OpenObserve's OTLP endpoint: the same path live data takes, so columns and
# types come out the same. Args: --arg kind logs|traces|metrics --arg device NAME
# Streams follow collector.yaml's routing by service.name.

def stream:
  if . == "claude-code" then "claude"
  elif (. // "" | startswith("codex")) then "codex"
  elif . == "cursor" then "cursor"
  elif . == "antigravity-cli" then "antigravity"
  elif . == "toolshelf" then "toolshelf"
  else "other" end;

def sv: to_entries | map({key, value: {stringValue: (.value | tostring)}});
# Whole numbers as intValue (token counts land as Int64, like live data).
def nv: to_entries | map({key, value: (
  if (.value | type) == "number" and (.value | floor) == .value and (.value | fabs) < 9e15
  then {intValue: (.value | floor | tostring)} else {doubleValue: .value} end)});
def bv: to_entries | map({key, value: {boolValue: .value}});
def attrs: (.s // {} | sv) + (.n // {} | nv) + (.b // {} | bv);
# The device stamp the collector adds live; an app's own value is kept.
def res: (.r // {}) | if has("device") then . else . + {device: $device} end;
# Leave out empty optional fields, as OTLP senders do.
def compact: with_entries(select(.value != "" and .value != null and .value != 0));

if $kind == "logs" then
  ((.r // {})["service.name"] | stream) + "\t" + ({
    resource: {attributes: (res | sv)},
    scopeLogs: [{
      scope: ({name: .scn, version: .scv} | compact),
      logRecords: [({
        timeUnixNano: .t, severityText: .st, severityNumber: .sn,
        traceId: .tid, spanId: .sid
      } | compact) + {body: {stringValue: (.body // "")}, attributes: attrs}]
    }]
  } | tojson)

elif $kind == "traces" then
  ((.r // {})["service.name"] | stream) + "\t" + ({
    resource: {attributes: (res | sv)},
    scopeSpans: [{
      scope: ({name: .scn, version: .scv} | compact),
      spans: [({
        traceId: .tid, spanId: .sid, parentSpanId: .pid, traceState: .tst, flags: .fl
      } | compact) + {
        name: .name, kind: .k,
        startTimeUnixNano: .t, endTimeUnixNano: .e,
        attributes: attrs,
        status: ({code: .sc, message: .sm} | compact),
        events: ((.ev // []) | map(fromjson | {
          name, timeUnixNano: (.timeUnixNano | tostring),
          attributes: ((.attributeMap // {}) | sv)
        }))
      }]
    }]
  } | tojson)

elif $kind == "metrics" then
  # .ty: Sum (default, as Claude's rows have no kind), Gauge or Histogram
  # (SigNoz keeps a histogram as per-bucket series, sent as counters);
  # .tp: Delta (default) or Cumulative; .mono: monotonic (default true).
  (.l | fromjson) as $l
  | ($l | with_entries(select(.key | startswith("__") | not))) as $labels
  | {timeUnixNano: .t, startTimeUnixNano: .t, asDouble: .v,
     attributes: ($labels | del(.["service.name"]) | sv)} as $point
  | "-\t" + ({
    resource: {attributes: ({"service.name": ($labels["service.name"] // "claude-code")}
                            + (if $labels.device then {} else {device: $device} end) | sv)},
    scopeMetrics: [{
      scope: ({name: $l["__scope.name__"], version: $l["__scope.version__"]} | compact),
      metrics: [{name: .m, unit: (.u // "")} + (
        if .ty == "Gauge" then {gauge: {dataPoints: [$point | del(.startTimeUnixNano)]}}
        else {sum: {aggregationTemporality: (if .tp == "Cumulative" then 2 else 1 end),
                    isMonotonic: (.mono // true), dataPoints: [$point]}} end)]
    }]
  } | tojson)

else error("kind must be logs, traces or metrics") end
