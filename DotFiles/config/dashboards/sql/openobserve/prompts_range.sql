-- oo: type=logs y=value
SELECT sum(n) AS value FROM (
  SELECT count(*) AS n FROM "claude" WHERE event_name = 'user_prompt'
  UNION ALL SELECT count(*) AS n FROM "codex" WHERE event_name = 'codex.user_prompt'
  UNION ALL SELECT count(*) AS n FROM "cursor" WHERE event_name = 'cursor.beforeSubmitPrompt'
  UNION ALL SELECT count(*) AS n FROM "antigravity"
    WHERE event_name = 'antigravity.step.completed' AND antigravity_step_type = 'CORTEX_STEP_TYPE_USER_INPUT'
)
