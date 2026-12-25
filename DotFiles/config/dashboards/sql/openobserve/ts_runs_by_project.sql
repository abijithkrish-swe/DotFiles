-- oo: type=traces x=project,tools y=runs,failed,total_s
SELECT
  toolshelf_project AS project,
  toolshelf_tools AS tools,
  count(*) AS runs,
  count(*) FILTER (WHERE span_status = 'ERROR') AS failed,
  round(sum(duration) / 1000000.0) AS total_s
FROM "toolshelf" WHERE operation_name = 'toolshelf.run'
GROUP BY project, tools
ORDER BY runs DESC
LIMIT 30
