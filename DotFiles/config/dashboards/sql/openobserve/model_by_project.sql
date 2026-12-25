-- oo: type=logs x=project,model,agent_config y=requests,pct_of_project_requests,cost_usd,output_tokens
SELECT
  project, model, agent_config, requests,
  round(100.0 * requests / sum(requests) OVER (PARTITION BY project, agent_config), 1) AS pct_of_project_requests,
  cost_usd, output_tokens
FROM (
  SELECT
    COALESCE(NULLIF(vcs_repository_name, ''), '(no repo)') AS project,
    model,
    agent_config,
    count(*) AS requests,
    round(sum(cost_usd), 2) AS cost_usd,
    sum(output_tokens) AS output_tokens
  FROM "claude"
  WHERE event_name = 'api_request'
  GROUP BY project, model, agent_config
)
ORDER BY project, cost_usd DESC
