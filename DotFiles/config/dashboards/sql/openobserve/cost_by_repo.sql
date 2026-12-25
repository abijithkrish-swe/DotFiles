-- oo: type=logs x=repository,agent_config y=requests,cost_usd
SELECT
  COALESCE(NULLIF(vcs_repository_name, ''), '(no repo)') AS repository,
  agent_config,
  count(*) AS requests,
  round(sum(cost_usd), 2) AS cost_usd
FROM "claude"
WHERE event_name = 'api_request'
GROUP BY repository, agent_config
ORDER BY cost_usd DESC
LIMIT 20
