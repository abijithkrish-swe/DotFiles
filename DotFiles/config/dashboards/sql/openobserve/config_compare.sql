-- oo: type=logs x=agent_config,plan y=active_days,prompts,api_requests,api_equiv_usd,usd_per_active_day,prompts_per_active_day,output_tokens_per_day,usd_per_prompt
SELECT agent_config, plan, active_days, prompts, api_requests, api_equiv_usd,
  round(api_equiv_usd / NULLIF(active_days, 0), 2) AS usd_per_active_day,
  round(1.0 * prompts / NULLIF(active_days, 0), 1) AS prompts_per_active_day,
  round(1.0 * output_t / NULLIF(active_days, 0)) AS output_tokens_per_day,
  round(api_equiv_usd / NULLIF(prompts, 0), 2) AS usd_per_prompt
FROM (
  SELECT agent_config,
    max(anthropic_plan) AS plan,
    count(DISTINCT CASE WHEN event_name = 'api_request'
      THEN to_char(to_timestamp_micros(_timestamp) + INTERVAL '330 minutes', '%Y-%m-%d') END) AS active_days,
    count(*) FILTER (WHERE event_name = 'user_prompt') AS prompts,
    count(*) FILTER (WHERE event_name = 'api_request') AS api_requests,
    round(sum(CASE WHEN event_name = 'api_request' THEN cost_usd ELSE 0 END), 2) AS api_equiv_usd,
    sum(CASE WHEN event_name = 'api_request' THEN output_tokens ELSE 0 END) AS output_t
  FROM "claude"
  WHERE event_name IN ('api_request', 'user_prompt')
  GROUP BY agent_config
)
ORDER BY agent_config
