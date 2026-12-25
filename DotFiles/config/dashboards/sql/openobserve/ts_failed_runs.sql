-- oo: type=traces x=time_ist,client,agent_config,project,program,exit_code,status,command,run_id
-- Newest first. run_id = the log at ~/.local/state/toolshelf/runs/<run_id>.log.
SELECT
  to_char(to_timestamp_micros(_timestamp) + INTERVAL '330 minutes', '%Y-%m-%d %H:%M:%S') AS time_ist,
  service_agent_client AS client,
  service_agent_config AS agent_config,
  toolshelf_project AS project,
  toolshelf_command_name AS program,
  process_exit_code AS exit_code,
  status_message AS status,
  substr(toolshelf_command, 1, 200) AS command,
  toolshelf_run_id AS run_id
FROM "toolshelf" WHERE operation_name = 'toolshelf.run' AND span_status = 'ERROR'
ORDER BY _timestamp DESC
LIMIT 50
