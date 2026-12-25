-- oo: type=logs x=workspace,last_used_ist y=prompts,conversations,turns,tool_calls,output_tokens
-- (Aliases never reuse a column name: OpenObserve fails the whole query on
-- GROUP BY with "Search SQL execute error".)
SELECT
  COALESCE(NULLIF(project, ''), '(no folder)') AS workspace,
  count(*) FILTER (WHERE event_name = 'cursor.beforeSubmitPrompt') AS prompts,
  count(DISTINCT conversation_id) FILTER (WHERE event_name = 'cursor.beforeSubmitPrompt') AS conversations,
  count(*) FILTER (WHERE event_name = 'cursor.stop') AS turns,
  count(*) FILTER (WHERE event_name IN ('cursor.afterShellExecution', 'cursor.afterMCPExecution', 'cursor.afterFileEdit')) AS tool_calls,
  sum(CASE WHEN event_name = 'cursor.stop' THEN output_tokens ELSE 0 END) AS output_tokens,
  to_char(to_timestamp_micros(max(_timestamp)) + INTERVAL '330 minutes', '%Y-%m-%d %H:%M') AS last_used_ist
FROM "cursor"
GROUP BY workspace
ORDER BY prompts DESC, turns DESC
