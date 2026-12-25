-- oo: type=logs x=ts breakdown=series y=value
-- Codex tokens per interval by type and model, from response.completed events
-- (the same numbers as its codex.turn.token_usage metric; input includes cached).
SELECT ts, series, sum(t) AS value FROM (
  SELECT histogram(_timestamp) AS ts, concat('input · ', model) AS series, sum(COALESCE(try_cast(input_token_count AS BIGINT), 0)) AS t
  FROM "codex" WHERE event_name = 'codex.sse_event' AND event_kind = 'response.completed' GROUP BY ts, series
  UNION ALL
  SELECT histogram(_timestamp) AS ts, concat('cached · ', model) AS series, sum(COALESCE(cached_token_count, 0)) AS t
  FROM "codex" WHERE event_name = 'codex.sse_event' AND event_kind = 'response.completed' GROUP BY ts, series
  UNION ALL
  SELECT histogram(_timestamp) AS ts, concat('output · ', model) AS series, sum(COALESCE(try_cast(output_token_count AS BIGINT), 0)) AS t
  FROM "codex" WHERE event_name = 'codex.sse_event' AND event_kind = 'response.completed' GROUP BY ts, series
  UNION ALL
  SELECT histogram(_timestamp) AS ts, concat('reasoning · ', model) AS series, sum(COALESCE(reasoning_token_count, 0)) AS t
  FROM "codex" WHERE event_name = 'codex.sse_event' AND event_kind = 'response.completed' GROUP BY ts, series
)
GROUP BY ts, series
ORDER BY ts
