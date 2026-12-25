-- oo: type=logs x=day breakdown=project y=value
-- The 8 costliest projects in the range by name; the rest as "(other)". (A join, not IN (subquery): OpenObserve refuses that here.)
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
    COALESCE(NULLIF(c.vcs_repository_name, ''), l.project, regexp_replace(f.folder, '^.*/', ''), '(no repo)') AS project,
    c._timestamp, c.model, c.agent_config, c.cost_usd, c.output_tokens,
    c.input_tokens, c.cache_read_tokens, c.cache_creation_tokens, c.context_window_size
  FROM "claude" c
  LEFT JOIN f ON c.session_id = f.f_session
  LEFT JOIN enrichment_tables."project_lookup" l ON f.folder = l.folder
  WHERE c.event_name = 'api_request'
)
, d AS (
  SELECT to_char(to_timestamp_micros(_timestamp) + INTERVAL '330 minutes', '%Y-%m-%d') AS day, project, cost_usd FROM r
),
top AS (
  SELECT project AS top_project, sum(cost_usd) AS c FROM d GROUP BY project ORDER BY c DESC LIMIT 8
)
SELECT day, COALESCE(top_project, '(other)') AS project, round(sum(cost_usd), 2) AS value
FROM d LEFT JOIN top ON d.project = top.top_project
GROUP BY day, COALESCE(top_project, '(other)')
ORDER BY day
