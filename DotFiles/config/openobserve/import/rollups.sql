-- SigNoz → OpenObserve history: one daily rollup table (obs_rollups), run
-- once per {table} (usage, tools, toolshelf). Rows go to the stream
-- `rollup_daily`, with `rollup` naming the table; _timestamp = the day at
-- IST midnight (µs). Kept as a long-term summary.
SELECT
  '{table}' AS rollup,
  toUnixTimestamp(toDateTime(day, 'Asia/Kolkata')) * 1000000 AS _timestamp,
  toString(day) AS day_ist,
  * EXCEPT day
FROM rollup.{table}_daily FINAL
