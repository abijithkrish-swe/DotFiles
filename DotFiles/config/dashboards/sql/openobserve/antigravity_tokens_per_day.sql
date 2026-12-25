-- oo: type=logs x=day breakdown=type y=value
SELECT day, type, sum(t) AS value FROM (
  SELECT to_char(to_timestamp_micros(_timestamp) + INTERVAL '330 minutes', '%Y-%m-%d') AS day, 'input' AS type, sum(gen_ai_usage_input_tokens) AS t
  FROM "antigravity" WHERE event_name = 'antigravity.gen_ai.usage' GROUP BY day
  UNION ALL
  SELECT to_char(to_timestamp_micros(_timestamp) + INTERVAL '330 minutes', '%Y-%m-%d') AS day, 'cache_read' AS type, sum(gen_ai_usage_cache_read_input_tokens) AS t
  FROM "antigravity" WHERE event_name = 'antigravity.gen_ai.usage' GROUP BY day
  UNION ALL
  SELECT to_char(to_timestamp_micros(_timestamp) + INTERVAL '330 minutes', '%Y-%m-%d') AS day, 'output' AS type, sum(gen_ai_usage_output_tokens) AS t
  FROM "antigravity" WHERE event_name = 'antigravity.gen_ai.usage' GROUP BY day
  UNION ALL
  SELECT to_char(to_timestamp_micros(_timestamp) + INTERVAL '330 minutes', '%Y-%m-%d') AS day, 'thinking' AS type, sum(antigravity_usage_thinking_output_tokens) AS t
  FROM "antigravity" WHERE event_name = 'antigravity.gen_ai.usage' GROUP BY day
)
GROUP BY day, type
ORDER BY day
