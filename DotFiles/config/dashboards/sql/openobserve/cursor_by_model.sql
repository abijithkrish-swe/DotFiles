-- oo: type=logs x=model y=turns,errors,aborted,input_tokens,cache_read_tokens,output_tokens
-- Cursor agent turns (cursor.stop from DotFiles/config/cursor/otel-hook.sh). The
-- hook has never received Cursor's cost estimate, so there are no cost columns.
SELECT
  model,
  count(*) AS turns,
  count(*) FILTER (WHERE status = 'error') AS errors,
  count(*) FILTER (WHERE status = 'aborted') AS aborted,
  sum(input_tokens) AS input_tokens,
  sum(cache_read_tokens) AS cache_read_tokens,
  sum(output_tokens) AS output_tokens
FROM "cursor"
WHERE event_name = 'cursor.stop'
GROUP BY model
ORDER BY turns DESC
