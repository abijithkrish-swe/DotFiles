-- oo: type=traces x=day breakdown=waiting_on y=hours
-- Hours tool calls waited for a decision, per IST day. Each wait counts at most
-- 10 minutes, so a prompt left open overnight doesn't swamp the chart.
SELECT
  to_char(to_timestamp_micros(_timestamp) + INTERVAL '330 minutes', '%Y-%m-%d') AS day,
  CASE WHEN source LIKE 'user%' THEN 'you' ELSE 'rules, hooks, auto mode' END AS waiting_on,
  round(sum(LEAST(duration, 600000000)) / 3600000000.0, 2) AS hours
FROM "claude"
WHERE operation_name = 'claude_code.tool.blocked_on_user'
GROUP BY day, waiting_on
ORDER BY day
