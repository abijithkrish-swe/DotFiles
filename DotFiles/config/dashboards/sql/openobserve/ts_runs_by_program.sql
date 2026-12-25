-- oo: type=traces x=program,client,agent_config,mode y=runs,failed,p50_ms,p95_ms
SELECT
  toolshelf_command_name AS program,
  service_agent_client AS client,
  service_agent_config AS agent_config,
  toolshelf_mode AS mode,
  count(*) AS runs,
  count(*) FILTER (WHERE span_status = 'ERROR') AS failed,
  round(approx_percentile_cont(CAST(duration AS DOUBLE), 0.5) / 1000.0) AS p50_ms,
  round(approx_percentile_cont(CAST(duration AS DOUBLE), 0.95) / 1000.0) AS p95_ms
FROM "toolshelf" WHERE operation_name = 'toolshelf.run'
GROUP BY program, client, agent_config, mode
ORDER BY runs DESC
LIMIT 30
