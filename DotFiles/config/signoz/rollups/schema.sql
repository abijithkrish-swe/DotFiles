-- Daily rollups: counts that outlive SigNoz's raw retention (logs/traces 90 days).
-- One row per IST day and dimension set; no TTL, so a day's numbers stay after
-- its raw events are deleted. A few MB a year.
--
-- Filled by refreshable materialized views inside ClickHouse (every hour, the
-- last 3 whole IST days, appended). ReplacingMergeTree keeps the newest row per
-- key (computed_at), so re-computing a day replaces it. Read with FINAL:
--   SELECT day, agent, sum(cost_usd) FROM rollup.usage_daily FINAL GROUP BY ALL
-- Days that need refilling (after an outage longer than 3 days): backfill.sql.
-- Applied by obs_rollups (idempotent). Docs/Observability.md, "Keeping history".

CREATE DATABASE IF NOT EXISTS rollup;

-- Every agent event per day: claude/myclaude, codex, cursor, antigravity, toolshelf.
-- Mapping as in the dashboards (usage_by_agent.sql): prompts, model calls,
-- tokens (Codex's cached tokens taken out of input, like the others), cost
-- (Claude's cost_usd, Cursor's list-price estimate). source: 'logs', or
-- 'metrics' for days filled from Claude's metrics (before 2026-12-04; no
-- prompt/call counts there).
CREATE TABLE IF NOT EXISTS rollup.usage_daily
(
    day                   Date,
    agent                 LowCardinality(String),
    project               String,
    model                 LowCardinality(String),
    event                 LowCardinality(String),
    source                LowCardinality(String),
    events                UInt64,
    prompts               UInt64,
    calls                 UInt64,
    input_tokens          Float64,
    output_tokens         Float64,
    cache_read_tokens     Float64,
    cache_creation_tokens Float64,
    cost_usd              Float64,
    sessions              UInt64,   -- distinct sessions in this row (not additive across rows)
    computed_at           DateTime
)
ENGINE = ReplacingMergeTree(computed_at)
ORDER BY (day, agent, project, model, event, source);

-- Tool calls per day: Claude tool_result (MCP server/tool, the Bash program),
-- Codex tool results, Cursor shell/MCP/edit events.
CREATE TABLE IF NOT EXISTS rollup.tools_daily
(
    day         Date,
    agent       LowCardinality(String),
    project     String,
    tool        String,
    calls       UInt64,
    ok          UInt64,
    total_ms    Float64,
    computed_at DateTime
)
ENGINE = ReplacingMergeTree(computed_at)
ORDER BY (day, agent, project, tool);

-- toolshelf runs per day (spans), by calling app, config, project, tools, mode.
CREATE TABLE IF NOT EXISTS rollup.toolshelf_daily
(
    day         Date,
    client      LowCardinality(String),
    config      LowCardinality(String),
    project     String,
    tools       String,
    mode        LowCardinality(String),
    runs        UInt64,
    failed      UInt64,
    total_s     Float64,
    computed_at DateTime
)
ENGINE = ReplacingMergeTree(computed_at)
ORDER BY (day, client, config, project, tools, mode);

-- The SELECTs below are shared with backfill.sql, which runs them without the
-- 3-day window. Keep the two in step (tests/signoz/rollups-test.zsh checks).

-- Each view: an inner query with one row per event (the dashboards' mapping),
-- an outer one summing per day. The inner WHERE's window line is what
-- backfill.sql replaces.

CREATE MATERIALIZED VIEW IF NOT EXISTS rollup.usage_daily_mv
REFRESH EVERY 1 HOUR APPEND TO rollup.usage_daily AS
SELECT
    day, agent, project, model, event, 'logs' AS source,
    count() AS events,
    countIf(is_prompt) AS prompts,
    countIf(is_call) AS calls,
    sumIf(input_t, is_call) AS input_tokens,
    sumIf(output_t, is_call) AS output_tokens,
    sumIf(cache_t, is_call) AS cache_read_tokens,
    sumIf(cache_w, is_call) AS cache_creation_tokens,
    sumIf(cost, is_call) AS cost_usd,
    uniqExactIf(session, session != '') AS sessions,
    now() AS computed_at
FROM
(
    SELECT
        toDate(fromUnixTimestamp64Nano(timestamp), 'Asia/Kolkata') AS day,
        resources_string['service.name'] AS svc,
        multiIf(svc = 'claude-code', resources_string['agent.config'],
                svc = 'antigravity-cli', 'antigravity',
                svc = 'cursor', 'cursor',
                startsWith(svc, 'codex'), 'codex', svc) AS agent,
        multiIf(attributes_string['vcs.repository.name'] != '', attributes_string['vcs.repository.name'],
                attributes_string['project'] != '', attributes_string['project'],
                attributes_string['toolshelf.project']) AS project,
        if(attributes_string['model'] != '', attributes_string['model'], attributes_string['gen_ai.request.model']) AS model,
        attributes_string['event.name'] AS event,
        (event IN ('user_prompt', 'codex.user_prompt', 'cursor.beforeSubmitPrompt')
         OR (event = 'antigravity.step.completed' AND attributes_string['antigravity.step.type'] = 'CORTEX_STEP_TYPE_USER_INPUT')) AS is_prompt,
        (event IN ('api_request', 'antigravity.gen_ai.usage', 'cursor.stop')
         OR (event = 'codex.sse_event' AND attributes_string['event.kind'] = 'response.completed')) AS is_call,
        multiIf(attributes_string['session.id'] != '', attributes_string['session.id'],
                attributes_string['conversation.id'] != '', attributes_string['conversation.id'],
                attributes_string['gen_ai.conversation.id']) AS session,
        multiIf(event = 'codex.sse_event', greatest(toFloat64OrZero(attributes_string['input_token_count']) - attributes_number['cached_token_count'], 0),
                event = 'antigravity.gen_ai.usage', attributes_number['gen_ai.usage.input_tokens'],
                attributes_number['input_tokens']) AS input_t,
        multiIf(event = 'codex.sse_event', toFloat64OrZero(attributes_string['output_token_count']),
                event = 'antigravity.gen_ai.usage', attributes_number['gen_ai.usage.output_tokens'],
                attributes_number['output_tokens']) AS output_t,
        multiIf(event = 'codex.sse_event', attributes_number['cached_token_count'],
                event = 'antigravity.gen_ai.usage', attributes_number['gen_ai.usage.cache_read.input_tokens'],
                attributes_number['cache_read_tokens']) AS cache_t,
        attributes_number['cache_creation_tokens'] AS cache_w,
        multiIf(event = 'api_request', attributes_number['cost_usd'],
                event = 'cursor.stop', attributes_number['raw_cost_cents'] / 100, 0) AS cost
    FROM signoz_logs.distributed_logs_v2
    WHERE ts_bucket_start >= toUnixTimestamp(now() - INTERVAL 4 DAY) AND day >= toDate(now(), 'Asia/Kolkata') - 2 -- window
)
GROUP BY day, agent, project, model, event;

CREATE MATERIALIZED VIEW IF NOT EXISTS rollup.tools_daily_mv
REFRESH EVERY 1 HOUR APPEND TO rollup.tools_daily AS
SELECT
    day, agent, project, tool,
    count() AS calls,
    countIf(success) AS ok,
    sum(ms) AS total_ms,
    now() AS computed_at
FROM
(
  SELECT
    toDate(fromUnixTimestamp64Nano(timestamp), 'Asia/Kolkata') AS day,
    resources_string['service.name'] AS svc,
    multiIf(svc = 'claude-code', resources_string['agent.config'],
            svc = 'cursor', 'cursor',
            startsWith(svc, 'codex'), 'codex', svc) AS agent,
    multiIf(attributes_string['vcs.repository.name'] != '', attributes_string['vcs.repository.name'],
            attributes_string['project']) AS project,
    attributes_string['event.name'] AS event,
    attributes_string['success'] = 'true' AS success,
    if(attributes_number['duration_ms'] > 0, attributes_number['duration_ms'], toFloat64OrZero(attributes_string['duration_ms'])) AS ms,
    multiIf(
      attributes_string['tool_name'] = 'mcp_tool',
        concat('mcp:', JSONExtractString(attributes_string['tool_parameters'], 'mcp_server_name'),
               '/', JSONExtractString(attributes_string['tool_parameters'], 'mcp_tool_name')),
      attributes_string['tool_name'] = 'Bash',
        concat('bash:', replaceRegexpOne(arrayFirst(w -> NOT match(w, '^\\w+='), splitByWhitespace(replaceRegexpOne(
          JSONExtractString(attributes_string['tool_parameters'], 'full_command'), '^(\\s*cd\\s+\\S+\\s*(&&|;)\\s*)+', ''))), '^.*/', '')),
      attributes_string['tool_name'] != '', attributes_string['tool_name'],
      replaceOne(event, 'cursor.after', 'cursor:')) AS tool
  FROM signoz_logs.distributed_logs_v2
  WHERE ts_bucket_start >= toUnixTimestamp(now() - INTERVAL 4 DAY) AND day >= toDate(now(), 'Asia/Kolkata') - 2 -- window
    AND event IN ('tool_result', 'codex.tool_result', 'cursor.afterShellExecution', 'cursor.afterMCPExecution', 'cursor.afterFileEdit')
)
GROUP BY day, agent, project, tool;

CREATE MATERIALIZED VIEW IF NOT EXISTS rollup.toolshelf_daily_mv
REFRESH EVERY 1 HOUR APPEND TO rollup.toolshelf_daily AS
SELECT
    toDate(timestamp, 'Asia/Kolkata') AS day,
    resources_string['agent.client'] AS client,
    resources_string['agent.config'] AS config,
    attributes_string['toolshelf.project'] AS project,
    attributes_string['toolshelf.tools'] AS tools,
    attributes_string['toolshelf.mode'] AS mode,
    count() AS runs,
    countIf(has_error) AS failed,
    sum(duration_nano) / 1e9 AS total_s,
    now() AS computed_at
FROM signoz_traces.distributed_signoz_index_v3
WHERE ts_bucket_start >= toUnixTimestamp(now() - INTERVAL 4 DAY) AND day >= toDate(now(), 'Asia/Kolkata') - 2 -- window
  AND resources_string['service.name'] = 'toolshelf' AND name = 'toolshelf.run'
GROUP BY day, client, config, project, tools, mode;
