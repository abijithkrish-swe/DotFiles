-- oo: type=traces x=ts breakdown=agent y=value
SELECT histogram(_timestamp) AS ts, concat(service_agent_client, ' ', service_agent_config) AS agent, count(*) AS value
FROM "toolshelf" WHERE operation_name = 'toolshelf.run'
GROUP BY ts, agent
ORDER BY ts
