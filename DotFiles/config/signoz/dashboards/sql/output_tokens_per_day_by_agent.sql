-- Output tokens per IST day, stacked by agent (claude, myclaude, codex,
-- antigravity, cursor): how much work each one did. Same sources as usage_by_agent.
SELECT
  toStartOfDay(fromUnixTimestamp64Nano(timestamp), 'Asia/Kolkata') AS ts,
  multiIf(resources_string['service.name'] = 'claude-code', resources_string['agent.config'],
          resources_string['service.name'] = 'antigravity-cli', 'antigravity',
          resources_string['service.name'] = 'cursor', 'cursor', 'codex') AS agent,
  sum(multiIf(attributes_string['event.name'] = 'codex.sse_event', toFloat64OrZero(attributes_string['output_token_count']),
              attributes_string['event.name'] = 'antigravity.gen_ai.usage', attributes_number['gen_ai.usage.output_tokens'],
              attributes_number['output_tokens'])) AS value
FROM signoz_logs.distributed_logs_v2
WHERE timestamp BETWEEN {{.start_timestamp_nano}} AND {{.end_timestamp_nano}}
  AND ts_bucket_start BETWEEN {{.start_timestamp}} - 1800 AND {{.end_timestamp}}
  AND (attributes_string['event.name'] IN ('api_request', 'antigravity.gen_ai.usage', 'cursor.stop')
       OR (attributes_string['event.name'] = 'codex.sse_event' AND attributes_string['event.kind'] = 'response.completed'))
GROUP BY ts, agent
ORDER BY ts
