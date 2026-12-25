-- oo: type=logs x=client,last_used_ist y=conversations,prompts,tool_calls,input_tokens,output_tokens
-- Codex sends no repo field; its only folder is `cwd` on run_sampling_request
-- spans, which stay in SigNoz (and later the home lab), and an OpenObserve log
-- query can't read a trace stream. So here: Codex conversations by client
-- (cli = Codex CLI, originator codex-tui; app = the ChatGPT/Codex app).
SELECT
  client,
  count(*) AS conversations,
  sum(prompts) AS prompts,
  sum(tool_calls) AS tool_calls,
  sum(input_tokens) AS input_tokens,
  sum(output_tokens) AS output_tokens,
  to_char(to_timestamp_micros(max(last_ts)) + INTERVAL '330 minutes', '%Y-%m-%d %H:%M') AS last_used_ist
FROM (
  SELECT conversation_id,
    CASE WHEN max(CASE WHEN originator = 'codex-tui' THEN 1 ELSE 0 END) = 1 THEN 'cli' ELSE 'app' END AS client,
    count(*) FILTER (WHERE event_name = 'codex.user_prompt') AS prompts,
    count(*) FILTER (WHERE event_name = 'codex.tool_result') AS tool_calls,
    sum(COALESCE(try_cast(input_token_count AS BIGINT), 0)) AS input_tokens,
    sum(COALESCE(try_cast(output_token_count AS BIGINT), 0)) AS output_tokens,
    max(_timestamp) AS last_ts
  FROM "codex"
  WHERE conversation_id IS NOT NULL AND conversation_id <> ''
  GROUP BY conversation_id
)
GROUP BY client
ORDER BY output_tokens DESC
