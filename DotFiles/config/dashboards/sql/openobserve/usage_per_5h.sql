-- oo: type=logs x=ts breakdown=agent_config y=value
-- Tumbling 5-hour blocks aligned to IST midnight (19800 s = +5:30).
SELECT
  to_timestamp_micros(((_timestamp + 19800000000) / 18000000000) * 18000000000 - 19800000000) AS ts,
  agent_config,
  sum(output_tokens) AS value
FROM "claude"
WHERE event_name = 'api_request'
GROUP BY ts, agent_config
ORDER BY ts
