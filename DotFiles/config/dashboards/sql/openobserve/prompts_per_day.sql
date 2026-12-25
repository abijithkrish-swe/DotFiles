-- oo: type=logs x=day breakdown=agent y=value
SELECT day, agent, sum(n) AS value FROM (
  SELECT to_char(to_timestamp_micros(_timestamp) + INTERVAL '330 minutes', '%Y-%m-%d') AS day, agent_config AS agent, count(*) AS n
  FROM "claude" WHERE event_name = 'user_prompt' GROUP BY day, agent
  UNION ALL
  SELECT to_char(to_timestamp_micros(_timestamp) + INTERVAL '330 minutes', '%Y-%m-%d') AS day, 'codex' AS agent, count(*) AS n
  FROM "codex" WHERE event_name = 'codex.user_prompt' GROUP BY day
  UNION ALL
  SELECT to_char(to_timestamp_micros(_timestamp) + INTERVAL '330 minutes', '%Y-%m-%d') AS day, 'cursor' AS agent, count(*) AS n
  FROM "cursor" WHERE event_name = 'cursor.beforeSubmitPrompt' GROUP BY day
  UNION ALL
  SELECT to_char(to_timestamp_micros(_timestamp) + INTERVAL '330 minutes', '%Y-%m-%d') AS day, 'antigravity' AS agent, count(*) AS n
  FROM "antigravity" WHERE event_name = 'antigravity.step.completed' AND antigravity_step_type = 'CORTEX_STEP_TYPE_USER_INPUT' GROUP BY day
)
GROUP BY day, agent
ORDER BY day
