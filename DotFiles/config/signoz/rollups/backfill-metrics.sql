-- Claude cost, tokens and sessions per day from Claude Code's metrics, for the
-- days whose raw logs are already gone (logs kept 15 days until Dec 2026;
-- metrics 30). Rows get source = 'metrics', event = 'api_request', and no
-- prompt/call counts (metrics don't have them).
-- Only days up to and including the first day that still has logs (that day's
-- logs may be partial, since retention drops whole parts); obs_rollups fills
-- the later days from logs. Re-running is safe (ReplacingMergeTree, same key).
-- {first_log_day} is filled in by obs_rollups.
INSERT INTO rollup.usage_daily
SELECT
    day, agent, project, model,
    'api_request' AS event, 'metrics' AS source,
    0 AS events, 0 AS prompts, 0 AS calls,
    sumIf(v, m = 'claude_code.token.usage' AND type = 'input')         AS input_tokens,
    sumIf(v, m = 'claude_code.token.usage' AND type = 'output')        AS output_tokens,
    sumIf(v, m = 'claude_code.token.usage' AND type = 'cacheRead')     AS cache_read_tokens,
    sumIf(v, m = 'claude_code.token.usage' AND type = 'cacheCreation') AS cache_creation_tokens,
    sumIf(v, m = 'claude_code.cost.usage')                             AS cost_usd,
    uniqExact(session)                                                 AS sessions,
    now() AS computed_at
FROM
(
    SELECT
        toDate(fromUnixTimestamp64Milli(s.unix_milli), 'Asia/Kolkata') AS day,
        s.metric_name AS m,
        s.value AS v,
        JSONExtractString(t.labels, 'agent.config')        AS agent,
        JSONExtractString(t.labels, 'vcs.repository.name') AS project,
        JSONExtractString(t.labels, 'model')               AS model,
        JSONExtractString(t.labels, 'type')                AS type,
        JSONExtractString(t.labels, 'session.id')          AS session
    FROM signoz_metrics.distributed_samples_v4 AS s
    INNER JOIN
    (
        SELECT fingerprint, any(labels) AS labels
        FROM signoz_metrics.distributed_time_series_v4
        WHERE metric_name IN ('claude_code.cost.usage', 'claude_code.token.usage')
        GROUP BY fingerprint
    ) AS t USING (fingerprint)
    WHERE s.metric_name IN ('claude_code.cost.usage', 'claude_code.token.usage')
)
WHERE day <= toDate('{first_log_day}')
GROUP BY day, agent, project, model;
