-- oo: type=logs x=hit_at_ist,agent_config,plan,model y=requests_prev_5h,api_equiv_usd_prev_5h,output_tokens_prev_5h
-- Each rate-limit error with that config's use in the 5 hours before it.
-- OpenObserve reads only the selected range, so a hit near its start counts
-- less than 5 hours: widen the range by 5 h for exact numbers.
-- Any case of "rate limit", and the API's rate_limit_error type.
WITH hits AS (
  SELECT _timestamp AS hit_ts, agent_config, anthropic_plan AS plan, model
  FROM "claude"
  WHERE event_name = 'api_error'
    AND (lower(error) LIKE '%rate limit%' OR lower(error) LIKE '%rate_limit%')
),
reqs AS (
  SELECT _timestamp AS ts, agent_config, cost_usd AS cost, output_tokens
  FROM "claude"
  WHERE event_name = 'api_request'
)
SELECT
  to_char(to_timestamp_micros(h.hit_ts) + INTERVAL '330 minutes', '%Y-%m-%d %H:%M:%S') AS hit_at_ist,
  h.agent_config AS agent_config, h.plan AS plan, h.model AS model,
  count(r.ts) AS requests_prev_5h,
  round(sum(r.cost), 2) AS api_equiv_usd_prev_5h,
  sum(r.output_tokens) AS output_tokens_prev_5h
FROM hits AS h
LEFT JOIN reqs AS r
  ON r.agent_config = h.agent_config AND r.ts BETWEEN h.hit_ts - 18000000000 AND h.hit_ts
GROUP BY h.hit_ts, h.agent_config, h.plan, h.model
ORDER BY h.hit_ts DESC
LIMIT 30
