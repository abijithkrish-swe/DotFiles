-- Cursor app use per project (last folder of the workspace root): prompts,
-- conversations, agent turns, tool calls, output tokens.
SELECT
  if(attributes_string['project'] = '', '(no folder)', attributes_string['project']) AS project,
  countIf(attributes_string['event.name'] = 'cursor.beforeSubmitPrompt') AS prompts,
  uniqExactIf(attributes_string['conversation.id'], attributes_string['event.name'] = 'cursor.beforeSubmitPrompt') AS conversations,
  countIf(attributes_string['event.name'] = 'cursor.stop') AS turns,
  countIf(attributes_string['event.name'] IN ('cursor.afterShellExecution', 'cursor.afterMCPExecution', 'cursor.afterFileEdit')) AS tool_calls,
  sumIf(attributes_number['output_tokens'], attributes_string['event.name'] = 'cursor.stop') AS output_tokens,
  formatDateTime(toTimeZone(fromUnixTimestamp64Nano(max(timestamp)), 'Asia/Kolkata'), '%Y-%m-%d %H:%i') AS last_used_ist
FROM signoz_logs.distributed_logs_v2
WHERE timestamp BETWEEN {{.start_timestamp_nano}} AND {{.end_timestamp_nano}}
  AND ts_bucket_start BETWEEN {{.start_timestamp}} - 1800 AND {{.end_timestamp}}
  AND resources_string['service.name'] = 'cursor'
GROUP BY project
ORDER BY prompts DESC, turns DESC
