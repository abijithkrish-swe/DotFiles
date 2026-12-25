-- oo: type=logs x=project,agent_config y=requests,cost_usd
-- Project = the git repo Claude reports; else the folder's row in the
-- project_lookup enrichment table; else the folder's own name (folders come
-- from claude-folder-hook.sh: event_name = session_folder); else (no repo).
WITH f AS (
  SELECT session_id AS f_session, min(folder) AS folder
  FROM "claude"
  WHERE event_name = 'session_folder'
  GROUP BY session_id
),
r AS (
  SELECT
    COALESCE(NULLIF(c.vcs_repository_name, ''), NULLIF(l.project, ''), regexp_replace(f.folder, '^.*/', ''), '(no repo)') AS project,
    c._timestamp, c.model, c.agent_config, c.cost_usd, c.output_tokens,
    c.input_tokens, c.cache_read_tokens, c.cache_creation_tokens, c.context_window_size
  FROM "claude" c
  LEFT JOIN f ON c.session_id = f.f_session
  LEFT JOIN (  -- the newest row per folder: appending a correction replaces it
    SELECT folder AS l_folder, project FROM (
      SELECT folder, project, row_number() OVER (PARTITION BY folder ORDER BY _timestamp DESC) AS rn
      FROM enrichment_tables."project_lookup") WHERE rn = 1
  ) l ON f.folder = l.l_folder
  WHERE c.event_name = 'api_request'
)
SELECT project, agent_config, count(*) AS requests, round(sum(cost_usd), 2) AS cost_usd
FROM r
GROUP BY project, agent_config
ORDER BY cost_usd DESC
LIMIT 20
