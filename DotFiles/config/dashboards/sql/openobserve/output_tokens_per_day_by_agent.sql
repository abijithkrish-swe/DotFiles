-- oo: type=logs x=day breakdown=agent y=value
-- Output tokens per IST day by agent. Same sources as usage_by_agent.
SELECT day, agent, sum(t) AS value FROM (
  SELECT to_char(to_timestamp_micros(_timestamp) + INTERVAL '330 minutes', '%Y-%m-%d') AS day, agent_config AS agent, sum(output_tokens) AS t
  FROM "claude" WHERE event_name = 'api_request' GROUP BY day, agent
  UNION ALL
  SELECT to_char(to_timestamp_micros(_timestamp) + INTERVAL '330 minutes', '%Y-%m-%d') AS day, 'codex' AS agent, sum(COALESCE(try_cast(output_token_count AS BIGINT), 0)) AS t
  FROM "codex" WHERE event_name = 'codex.sse_event' AND event_kind = 'response.completed' GROUP BY day
  UNION ALL
  SELECT to_char(to_timestamp_micros(_timestamp) + INTERVAL '330 minutes', '%Y-%m-%d') AS day, 'antigravity' AS agent, sum(gen_ai_usage_output_tokens) AS t
  FROM "antigravity" WHERE event_name = 'antigravity.gen_ai.usage' GROUP BY day
  UNION ALL
  SELECT to_char(to_timestamp_micros(_timestamp) + INTERVAL '330 minutes', '%Y-%m-%d') AS day, 'cursor' AS agent, sum(output_tokens) AS t
  FROM "cursor" WHERE event_name = 'cursor.stop' GROUP BY day
)
GROUP BY day, agent
ORDER BY day
