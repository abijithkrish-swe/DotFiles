-- Which agent do I use most: claude, myclaude, codex, antigravity, cursor.
-- One row per agent over the time range: active IST days, prompts, sessions,
-- model calls and tokens, normalised from each agent's own events:
--   claude/myclaude  user_prompt; api_request (input/output/cache_read_tokens, cost_usd)
--   codex            codex.user_prompt; codex.sse_event response.completed (*_token_count)
--   antigravity      USER_INPUT steps; antigravity.gen_ai.usage (gen_ai.usage.*)
--   cursor           cursor.beforeSubmitPrompt; cursor.stop (*_tokens, raw_cost_cents)
-- est_cost_usd: Claude's cost_usd and Cursor's list-price estimate; Codex and
-- Antigravity send no cost. Plans don't bill these amounts.
WITH rows AS (
  SELECT
    multiIf(resources_string['service.name'] = 'claude-code', resources_string['agent.config'],
            resources_string['service.name'] = 'antigravity-cli', 'antigravity',
            resources_string['service.name'] = 'cursor', 'cursor', 'codex') AS agent,
    attributes_string['event.name'] AS ev,
    toDate(fromUnixTimestamp64Nano(timestamp), 'Asia/Kolkata') AS day,
    multiIf(attributes_string['session.id'] != '', attributes_string['session.id'],
            attributes_string['conversation.id'] != '', attributes_string['conversation.id'],
            attributes_string['gen_ai.conversation.id']) AS session,
    (ev IN ('user_prompt', 'codex.user_prompt', 'cursor.beforeSubmitPrompt')
     OR (ev = 'antigravity.step.completed' AND attributes_string['antigravity.step.type'] = 'CORTEX_STEP_TYPE_USER_INPUT')) AS is_prompt,
    (ev IN ('api_request', 'antigravity.gen_ai.usage', 'cursor.stop')
     OR (ev = 'codex.sse_event' AND attributes_string['event.kind'] = 'response.completed')) AS is_call,
    -- Codex counts cached tokens inside input_token_count; the others report
    -- them separately, so subtract them to keep input_tokens like-for-like.
    multiIf(ev = 'codex.sse_event', greatest(toFloat64OrZero(attributes_string['input_token_count']) - attributes_number['cached_token_count'], 0),
            ev = 'antigravity.gen_ai.usage', attributes_number['gen_ai.usage.input_tokens'],
            attributes_number['input_tokens']) AS input_t,
    multiIf(ev = 'codex.sse_event', toFloat64OrZero(attributes_string['output_token_count']),
            ev = 'antigravity.gen_ai.usage', attributes_number['gen_ai.usage.output_tokens'],
            attributes_number['output_tokens']) AS output_t,
    multiIf(ev = 'codex.sse_event', attributes_number['cached_token_count'],
            ev = 'antigravity.gen_ai.usage', attributes_number['gen_ai.usage.cache_read.input_tokens'],
            attributes_number['cache_read_tokens']) AS cache_t,
    multiIf(ev = 'api_request', attributes_number['cost_usd'],
            ev = 'cursor.stop', attributes_number['raw_cost_cents'] / 100, 0) AS cost
  FROM signoz_logs.distributed_logs_v2
  WHERE timestamp BETWEEN {{.start_timestamp_nano}} AND {{.end_timestamp_nano}}
    AND ts_bucket_start BETWEEN {{.start_timestamp}} - 1800 AND {{.end_timestamp}}
    AND attributes_string['event.name'] IN ('user_prompt', 'codex.user_prompt', 'cursor.beforeSubmitPrompt',
        'antigravity.step.completed', 'api_request', 'codex.sse_event', 'antigravity.gen_ai.usage', 'cursor.stop')
)
SELECT
  agent,
  uniqExactIf(day, is_prompt OR is_call) AS active_days,
  countIf(is_prompt) AS prompts,
  round(100 * countIf(is_prompt) / sum(countIf(is_prompt)) OVER (), 1) AS prompt_share_pct,
  uniqExactIf(session, is_prompt AND session != '') AS sessions,
  countIf(is_call) AS model_calls,
  sumIf(input_t, is_call) AS input_tokens,
  sumIf(cache_t, is_call) AS cache_read_tokens,
  sumIf(output_t, is_call) AS output_tokens,
  round(100 * sumIf(output_t, is_call) / sum(sumIf(output_t, is_call)) OVER (), 1) AS output_share_pct,
  round(sumIf(cost, is_call), 2) AS est_cost_usd
FROM rows
GROUP BY agent
ORDER BY prompts DESC
