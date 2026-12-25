-- oo: type=logs x=model,agent_config y=requests,cost_usd,avg_cost_per_request
SELECT
  model,
  agent_config,
  count(*) AS requests,
  round(sum(cost_usd), 2) AS cost_usd,
  round(avg(cost_usd), 4) AS avg_cost_per_request
FROM "claude"
WHERE event_name = 'api_request'
GROUP BY model, agent_config
ORDER BY cost_usd DESC
