SELECT
  toStartOfDay(fromUnixTimestamp64Nano(timestamp), 'Asia/Kolkata') AS ts,
  multiIf(resources_string['service.name'] = 'claude-code', resources_string['agent.config'],
          resources_string['service.name'] = 'antigravity-cli', 'antigravity',
          resources_string['service.name'] = 'cursor', 'cursor', 'codex') AS source,
  count() AS value
FROM signoz_logs.distributed_logs_v2
WHERE timestamp BETWEEN {{.start_timestamp_nano}} AND {{.end_timestamp_nano}}
  AND ts_bucket_start BETWEEN {{.start_timestamp}} - 1800 AND {{.end_timestamp}}
  AND (attributes_string['event.name'] IN ('user_prompt', 'codex.user_prompt', 'cursor.beforeSubmitPrompt')
       OR (attributes_string['event.name'] = 'antigravity.step.completed'
           AND attributes_string['antigravity.step.type'] = 'CORTEX_STEP_TYPE_USER_INPUT'))
GROUP BY ts, source
ORDER BY ts
