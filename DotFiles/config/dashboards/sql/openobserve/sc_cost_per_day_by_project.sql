-- oo: type=logs x=day breakdown=project y=value
-- The 8 costliest projects in the range by name; the rest as "(other)".
-- (A join, not IN (subquery): OpenObserve refuses that here.)
WITH r AS (
  SELECT to_char(to_timestamp_micros(_timestamp) + INTERVAL '330 minutes', '%Y-%m-%d') AS day,
         COALESCE(NULLIF(vcs_repository_name, ''), '(no repo)') AS repo, cost_usd
  FROM "claude" WHERE event_name = 'api_request'
),
top AS (
  SELECT repo AS top_repo, sum(cost_usd) AS c FROM r GROUP BY repo ORDER BY c DESC LIMIT 8
)
SELECT day, COALESCE(top_repo, '(other)') AS project, round(sum(cost_usd), 2) AS value
FROM r LEFT JOIN top ON r.repo = top.top_repo
GROUP BY day, COALESCE(top_repo, '(other)')
ORDER BY day
