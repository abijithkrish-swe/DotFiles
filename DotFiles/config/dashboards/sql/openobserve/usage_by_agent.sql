-- oo: type=logs x=agent y=active_days,prompts,prompt_share_pct,sessions,model_calls,input_tokens,cache_read_tokens,output_tokens,output_share_pct,est_cost_usd
-- Which agent do I use most. One row per agent; each stream's own events
-- normalised to: day, session, is_prompt, is_call, input/output/cache tokens, cost.
--   claude/myclaude  user_prompt; api_request (input/output/cache_read_tokens, cost_usd)
--   codex            codex.user_prompt; codex.sse_event response.completed (*_token_count;
--                    its input includes cached tokens, so they are subtracted)
--   antigravity      USER_INPUT steps; antigravity.gen_ai.usage (gen_ai_usage_*)
--   cursor           cursor.beforeSubmitPrompt; cursor.stop (*_tokens). Cursor's hook
--                    has never received a cost estimate, so its cost is 0.
WITH r AS (
  SELECT agent_config AS agent, _timestamp, session_id AS session,
         event_name = 'user_prompt' AS is_prompt, event_name = 'api_request' AS is_call,
         COALESCE(input_tokens, 0) AS input_t, COALESCE(output_tokens, 0) AS output_t,
         COALESCE(cache_read_tokens, 0) AS cache_t, COALESCE(cost_usd, 0) AS cost
  FROM "claude" WHERE event_name IN ('user_prompt', 'api_request')
  UNION ALL
  SELECT 'codex' AS agent, _timestamp, conversation_id AS session,
         event_name = 'codex.user_prompt' AS is_prompt, event_name = 'codex.sse_event' AS is_call,
         greatest(COALESCE(try_cast(input_token_count AS BIGINT), 0) - COALESCE(cached_token_count, 0), 0) AS input_t,
         COALESCE(try_cast(output_token_count AS BIGINT), 0) AS output_t,
         COALESCE(cached_token_count, 0) AS cache_t, 0.0 AS cost
  FROM "codex" WHERE event_name = 'codex.user_prompt' OR (event_name = 'codex.sse_event' AND event_kind = 'response.completed')
  UNION ALL
  SELECT 'antigravity' AS agent, _timestamp, gen_ai_conversation_id AS session,
         event_name = 'antigravity.step.completed' AS is_prompt, event_name = 'antigravity.gen_ai.usage' AS is_call,
         COALESCE(gen_ai_usage_input_tokens, 0) AS input_t, COALESCE(gen_ai_usage_output_tokens, 0) AS output_t,
         COALESCE(gen_ai_usage_cache_read_input_tokens, 0) AS cache_t, 0.0 AS cost
  FROM "antigravity"
  WHERE event_name = 'antigravity.gen_ai.usage'
     OR (event_name = 'antigravity.step.completed' AND antigravity_step_type = 'CORTEX_STEP_TYPE_USER_INPUT')
  UNION ALL
  SELECT 'cursor' AS agent, _timestamp, conversation_id AS session,
         event_name = 'cursor.beforeSubmitPrompt' AS is_prompt, event_name = 'cursor.stop' AS is_call,
         COALESCE(input_tokens, 0) AS input_t, COALESCE(output_tokens, 0) AS output_t,
         COALESCE(cache_read_tokens, 0) AS cache_t, 0.0 AS cost
  FROM "cursor" WHERE event_name IN ('cursor.beforeSubmitPrompt', 'cursor.stop')
),
a AS (
  SELECT agent,
    count(DISTINCT to_char(to_timestamp_micros(_timestamp) + INTERVAL '330 minutes', '%Y-%m-%d')) AS active_days,
    count(*) FILTER (WHERE is_prompt) AS prompts,
    count(DISTINCT session) FILTER (WHERE is_prompt AND session <> '') AS sessions,
    count(*) FILTER (WHERE is_call) AS model_calls,
    sum(CASE WHEN is_call THEN input_t ELSE 0 END) AS input_tokens,
    sum(CASE WHEN is_call THEN cache_t ELSE 0 END) AS cache_read_tokens,
    sum(CASE WHEN is_call THEN output_t ELSE 0 END) AS output_tokens,
    round(sum(CASE WHEN is_call THEN cost ELSE 0 END), 2) AS est_cost_usd
  FROM r GROUP BY agent
)
SELECT agent, active_days, prompts,
  round(100.0 * prompts / sum(prompts) OVER (), 1) AS prompt_share_pct,
  sessions, model_calls, input_tokens, cache_read_tokens, output_tokens,
  round(100.0 * output_tokens / sum(output_tokens) OVER (), 1) AS output_share_pct,
  est_cost_usd
FROM a
ORDER BY prompts DESC
