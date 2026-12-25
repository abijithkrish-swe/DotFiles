# Observability: AI usage in OpenObserve (and SigNoz, until it's retired)

What gets measured, where it goes, and **why each setting is what it is**, so
it can be changed later on purpose. Everything stays on this Mac.

- **Stack:** OpenObserve, native, behind an OpenTelemetry Collector (`oo_setup`,
  `oo_status`). SigNoz on Colima (`obs_start`) runs beside it during the move.
- **UI:** OpenObserve `http://localhost:5080`; SigNoz `http://localhost:18080`.
- **OTLP (what every agent sends to):** gRPC `127.0.0.1:4317`, HTTP `127.0.0.1:4318`,
  the collector. SigNoz's own ingester moved to 14317/14318.
- `devhelp observability`.

## OpenObserve (2026-12-25)

Why: SigNoz needs ClickHouse, Keeper, Postgres and its collector in the Colima
VM (~2.5 GB). OpenObserve is one native program that stores Parquet files.

**What runs** (both components in the manifest, started by launchd at login
from plists `oo_setup` writes, `com.dotfiles.openobserve` / `com.dotfiles.otelcol`):

```
agents ──OTLP, no login──▶ collector 127.0.0.1:4317/4318 ──OTLP/HTTP + login──▶ OpenObserve 127.0.0.1:5080
                                   └── oo_signoz_copy on ──▶ SigNoz 14317 (during the comparison)
```

- **Edition:** open source, AGPL-3.0, run unmodified (no obligations for local
  use). Downloaded from downloads.openobserve.ai; checksum in the manifest. The
  binary is ad-hoc signed, not notarized.
- **Settings:** `DotFiles/config/openobserve/openobserve.env`: `127.0.0.1` only;
  telemetry, usage reports and `/metrics` off; 730-day retention; records up to
  2 years old accepted (for the SigNoz history).
- **Memory:** by default OpenObserve budgets 80% of RAM (19.2 GB of 24) for its
  caches; the startup log prints the table. `ZO_MEMORY_BUDGET_PERCENT=6`
  makes it 1.44 GB here, with incoming data (memtable) at ~175 MB. Measured
  2026-12-25 just after setup: OpenObserve 250 MB, collector 167 MB (vs
  SigNoz's ~2.5 GB in the VM). `ZO_MEM_TABLE_MAX_SIZE` is deprecated in 1.3.
- **Nothing goes out:** 1.3.0 downloads on its own GeoIP databases
  (geoip.zinclabs.dev), redaction patterns and an LLM price list
  (raw.githubusercontent.com). Found by running it in toolshelf's sandbox,
  where the network is blocked and each attempt logs a warning. All are off in
  the settings (the patterns have no switch; their URL points at a closed local
  port), plus synthetics, headless Chrome, public dashboards, the built-in MCP
  server. Re-check after an upgrade: a minute in the sandbox with no
  `WARN`/`ERROR` lines.
- **Login:** OpenObserve refuses unauthenticated data (401), even on localhost.
  The open-source edition has service accounts: `oo_setup` creates
  `collector@obs.local` and stores `Basic base64(user:token)` in
  `~/.config/secrets/openobserve-ingest` (mode 600), which only `run.sh`
  reads. Every account has full access in this edition (no roles), so treat
  the token like the admin password; `oo_new_token` replaces it. The admin
  password is asked once and never stored.
- **Streams:** logs and traces go to one stream per agent (`claude`, `codex`,
  `cursor`, `antigravity`, `toolshelf`, `other`), routed by `service.name`, so
  one agent's data can be moved on its own (home lab). Metrics: one stream per
  metric name (`claude_code_cost_usage`, …).
- **Agents (read data, copy dashboards):** toolshelf's `telemetry_query`,
  `telemetry_schema` and `telemetry_config` (OpenObserve and SigNoz
  adapters). Toolshelf holds the keys: `~/.config/toolshelf/openobserve-agents`
  (service account `agents@obs.local`, `oo_setup --agent-token`) and
  `~/.config/toolshelf/signoz-key` (a SigNoz service-account key the user
  saves). The limits come from the endpoints toolshelf calls: search
  (SigNoz: one SELECT, no file or network table functions), and list, get and
  put for dashboards and alerts. No deletes. Calls are logged to
  `~/.local/state/toolshelf/observability.jsonl`. Agents can't read either
  folder of keys: the guard blocks commands naming `~/.config/secrets` or
  `~/.config/toolshelf`, and Claude's Read tool is denied there.
- **Device:** the collector adds `device` to every record (the short host name,
  or `OBS_DEVICE`), so several machines can feed one OpenObserve. An app that
  sets `device` itself keeps its value. Telling agents apart needs no token
  per agent: `service.name` and the streams already do.
- **Others (a teammate, no dotfiles):** each app sends straight to OpenObserve
  with a service-account token in its own OTLP headers (`stream-name` picks
  the stream). A zip with a README for their agent follows the dashboards.
- **How OTLP lands** (tested with 1.3.0): attributes and resource attributes
  become columns with dots as underscores (`agent.config` → `agent_config`,
  `session.id` → `session_id`); traces prefix resource attributes with
  `service_` (`service_agent_config`). Metric rows keep `value`,
  `aggregation_temporality` (cumulative or delta) and `is_monotonic`;
  histograms become `<name>_bucket` (with `le`), `_count` and `_sum`.
  SQL is Apache DataFusion; `histogram(_timestamp, '1 day')` buckets by time.
- **History import (from SigNoz):** `oo_signoz_export` reads SigNoz's
  ClickHouse (`docker exec … clickhouse-client`, queries in
  `~/.config/openobserve/import/*.sql`), and `to-otlp.jq` turns each row back
  into OTLP/JSON with its original time. `oo_import` sends the batches to
  OpenObserve's own OTLP endpoint, the same path live data takes, so the
  columns and types match. It uses the collector's token and moves each sent
  file to `done/`, so a stopped run picks up where it left off. The cutoff is
  OpenObserve's first record, so nothing is counted twice. What moves:
  - all logs and events, routed to the per-agent streams with `device` added
  - spans from Claude Code, toolshelf and Antigravity. Codex's app-server
    spans (2.9M internal steps, used by no dashboard) stay in SigNoz.
  - every Claude Code metric (delta sums; they go back 9 days further than
    the logs). `--only metrics --skip-metric NAME` adds metrics missed
    earlier without sending the others twice; the cutoff is saved in
    `~/.local/state/openobserve/import-cutoff-us` at the first export.
  - the `obs_rollups` daily tables, into one `rollup_daily` stream (column
    `rollup` = usage, tools or toolshelf)

  Codex's internal histogram metrics are skipped too. They and the Codex
  spans go to the home lab with `oo_lab_export` (below). Prompt and
  response text was never stored: SigNoz holds only `<REDACTED>`.
- **Home-lab copy (`oo_lab_export`):** everything SigNoz has up to now, in two
  parts that `oo_import` reads on the lab: `personal/` (myclaude, Codex with
  its app-server spans and all its metrics, Cursor, Antigravity, toolshelf
  runs from both configs, anything else) and `work-claude/` (Claude Code
  under `agent.config=claude`, to import or leave out there). Each becomes a
  `.tar.gz` (tar, not zip: every Linux box has it), read back once to check
  it. The raw folders stay until you delete them; the command is printed.
  Measured 2026-12-26: personal 161k logs, 2.98M spans, 5.16M metric points;
  work 364k logs, 136k spans, 68k points. SigNoz keeps it in ~0.6 GB, the
  OTLP/JSON files are ~10 GB, the archives ~1 GB. Metrics keep their kind:
  gauges stay gauges, counters keep delta or cumulative, histograms arrive
  as SigNoz stores them (one `…bucket` series per `le`, plus `…count`,
  `…sum`). SigNoz's own `signoz_*` span metrics are left out (the lab can
  compute them again from the spans). Data after the export stays in the
  Mac's OpenObserve until the lab receives it live.
- **Project names:** Claude Code names a project only from the folder's git
  remote, so work in folders without one (learning folders, iCloud, scratch)
  showed as "(no repo)". Its telemetry has no folder, only `session.id`.
  - `claude-folder-hook.sh` (Claude hooks SessionStart and UserPromptSubmit,
    merged by `install_copy.sh agents`) sends one record per prompt to the
    `claude` stream: `event_name=session_folder`, `session_id`, `folder`,
    `agent_config`. Never the prompt. It sends to Claude's own
    `OTEL_EXPORTER_OTLP_*` settings (gRPC :4317 becomes HTTP :4318), so it also
    works when a machine sends straight to OpenObserve with headers. Every
    prompt, not only session start: queries read records inside their time
    range, and a long session would lose its folder.
  - Dashboards name the project: git repo → the folder's row in the
    `project_lookup` enrichment table → the folder's own name → (no repo).
    A session's folder is its shortest one (`min`: Claude also records
    subfolders it moves into).
  - `project_lookup` (columns `folder,project`) renames or merges folders. Add
    rows with `oo_lookup add <folder> <name>` or in the UI (Pipelines →
    Enrichment tables, append a CSV). Lookup rows apply to every time range.
    Queries must write it as `enrichment_tables."project_lookup"`, and the
    table must exist (`oo_lookup init`), or every project panel fails.
  - `oo_claude_folders` loads past sessions' folders from Claude's transcripts
    (`<config>/projects/*/*.jsonl`): one record per session per active hour.
- **Tests:** `tests/openobserve/setup-test.zsh` (through toolshelf with tools
  `openobserve` and `otelcol`): first run, token rotation, per-agent routing.
  `tests/openobserve/import-test.zsh` (tools `openobserve`): rows shaped like
  the ClickHouse export are converted, batched and imported, then checked for
  streams, columns, types, device, span events, metrics and rollups.
  `tests/openobserve/project-test.zsh` (tools `openobserve`): the folder hook
  sent straight to OpenObserve, `oo_lookup`, `oo_claude_folders` from fake
  transcripts, and every query that groups by project.

## Goals

1. **AI usage for real decisions:** how much work AI actually does, and which
   agents and tools earn their subscription: cost, tokens, sessions, active
   time, tools used.
2. **Keep `claude` and `myclaude` apart.** They used to mix in shared logs.
3. **Learn observability and SRE** on real data: traces and flame graphs, RED
   metrics, dashboards, alerts, ClickHouse SQL.

## Sources

| Source | Status | How |
|---|---|---|
| Claude Code (`claude`, `myclaude`, the Claude app's Code tab) | ✅ | `env` block in `DotFiles/config/agents/claude-settings.json`, merged by `install_copy.sh agents` |
| Codex (CLI, Codex in ChatGPT) | ✅ | `[otel]` section in `~/.codex/config.toml`, pasted by hand (below) |
| toolshelf `run` | ✅ | built in (toolshelf-mcp `src/telemetry.ts`): a trace per run, a `toolshelf.blocked` event per blocklist hit. Default endpoint `http://127.0.0.1:4318`; `TOOLSHELF_OTLP_ENDPOINT=off` disables it. Details in the toolshelf README → Telemetry |

## Claude Code settings

They're set in `DotFiles/config/agents/claude-settings.json` → `env`, then
`sh install_copy.sh agents` merges them into **both** configs' `settings.json`.
Restart sessions afterwards. Settings apply to every session.

| Setting | Value | Why |
|---|---|---|
| `CLAUDE_CODE_ENABLE_TELEMETRY` | `1` | The master switch; nothing is exported without it. |
| `OTEL_METRICS_EXPORTER` | `otlp` | Metrics: cost, tokens, sessions, active time, lines changed, commits/PRs, edit decisions. |
| `OTEL_LOGS_EXPORTER` | `otlp` | Events: every API request (model, cost, tokens, duration), tool result (tool, duration, success), error, refusal, permission decision. The richest data for "which tools do I use". |
| `OTEL_TRACES_EXPORTER` | `otlp` | Traces: one span tree per prompt, interaction → LLM request → tool → blocked-on-you / execution. This is where flame graphs come from. |
| `CLAUDE_CODE_ENHANCED_TELEMETRY_BETA` | `1` | Traces are beta in Claude Code and need this. |
| `OTEL_EXPORTER_OTLP_PROTOCOL` | `grpc` | Port 4317 is SigNoz's gRPC receiver. |
| `OTEL_EXPORTER_OTLP_ENDPOINT` | `http://127.0.0.1:4317` | **`127.0.0.1`, not `localhost`:** the proxy helper's `no_proxy` lists `127.0.0.1` but not `localhost`, so `localhost` would go into the zero-trust proxy and be lost. |
| `OTEL_RESOURCE_ATTRIBUTES` | `agent.config=claude` / `agent.config=myclaude` | The merge fills in `{agent_config}` per config dir, so every metric, event and span says which config produced it. Filter or group by `agent.config` in SigNoz. |
| `OTEL_LOG_TOOL_DETAILS` | `1` | Adds Bash commands, MCP server/tool names and skill names to tool events, for "which tools and MCPs do I really use". Commands are locally stored data; see the privacy notes. |
| `OTEL_METRICS_INCLUDE_VERSION` | `true` | `app.version` on metrics: compare behaviour and cost across Claude Code versions. |
| `OTEL_METRICS_INCLUDE_ENTRYPOINT` | `true` | `app.entrypoint`: the CLI vs the desktop app vs IDE. |
| `OTEL_METRICS_INCLUDE_REPOSITORY` | `true` | The repo name/owner on metrics: cost and work **per project**. |
| `OTEL_METRIC_EXPORT_INTERVAL` | `15000` | Metrics every 15 s instead of 60 s, so dashboards react while you learn. Raise it to `60000` to cut volume. (Until 2026-12-26 this was misspelled `OTEL_METRICS_…`, which Claude ignores, so metrics came every 60 s; the old key may still sit in settings.json, harmless.) |

Left at their defaults, all fine: `session.id` and account ids on metrics
(per-session drill-down), delta temporality, and the logs and traces export
intervals (5 s).

### Not set, on purpose: turn on if needed

| Setting | What it would add | Why it's off |
|---|---|---|
| `OTEL_LOG_USER_PROMPTS=1` (and `OTEL_LOG_ASSISTANT_RESPONSES=1`, which falls back to it) | The full **text** of every prompt and every reply, in ClickHouse. | Anything pasted into a prompt, secrets included, would be stored in another place, readable through SigNoz. The session transcripts in `~/.claude/projects/` already hold the text. Lengths are recorded anyway (`prompt_length`, `response_length`). Turn on for prompt-quality analysis, and think about retention first. |
| `OTEL_LOG_RAW_API_BODIES=1` (or `file:<dir>`) | Every API request and response body: the **whole conversation history** each time. | Very large, since each request repeats the conversation, and it's the same secrets concern, multiplied. Only for debugging the API itself. |

To change any of these, edit `claude-settings.json` → `env`, run
`sh install_copy.sh agents` (it reports each changed value), and restart the
sessions. To turn telemetry off entirely, set `CLAUDE_CODE_ENABLE_TELEMETRY`
to `"0"`.

## Codex settings

Codex reads OTel settings only from its own `~/.codex/config.toml`, and agents
can't edit that file (deny rules and the blocklist), so you **paste this in by
hand**, at the end of the file. Then restart the ChatGPT app (and any `codex`
CLI sessions):

```toml
[otel]
environment = "local"
log_user_prompt = false
tool_result = { max_bytes = 0 }
exporter         = { otlp-grpc = { endpoint = "http://127.0.0.1:4317" } }
trace_exporter   = { otlp-grpc = { endpoint = "http://127.0.0.1:4317" } }
metrics_exporter = { otlp-grpc = { endpoint = "http://127.0.0.1:4317" } }
```

| Setting | Value | Why |
|---|---|---|
| `exporter` | OTLP gRPC | Events: `codex.conversation_starts`, `codex.api_request`, `codex.sse_event`, `codex.tool_decision`, `codex.tool_result`, `codex.user_prompt`. |
| `trace_exporter` | OTLP gRPC | Spans per turn and tool call, for flame graphs. |
| `metrics_exporter` | OTLP gRPC | `codex.turn.token_usage.*`, `codex.turn.cost_microusd`, `codex.turn.e2e_duration_ms`, `codex.turn.ttft.duration_ms`, `codex.tool.call(.duration_ms)`, `codex.api_request(.duration_ms)`. Codex can also send metrics to `statsig` (OpenAI's service). Pointing this at SigNoz keeps them here. |
| endpoint | `http://127.0.0.1:4317` | The same `127.0.0.1` reason as for Claude Code. |
| `environment` | `local` | Codex adds it to every event; useful only to tell machines apart. |
| `log_user_prompt` | `false` (the default) | Written out so the choice is visible. `true` would store prompt text; the reasons it's off are the same as for Claude Code's `OTEL_LOG_USER_PROMPTS`. |
| `tool_result.max_bytes` | `0` | **By default Codex logs the first ~2 KB of every tool's output** (`output` on `codex.tool_result`): file contents, command output, MCP replies. The first test run stored lines of work code. `0` keeps the event (tool, duration, success, arguments) without the output. This is stricter than Claude Code, which never logs tool output. Raise it only for debugging. |

**What Codex doesn't report:** there's no cost on a ChatGPT subscription
(`codex.turn.cost_microusd` never appeared). Tokens per model are there
(`codex.turn.token_usage`, `token_type` input/cached_input/output/
reasoning_output). Usage is measured in tokens and turns, not dollars.

**Trace volume:** Codex traces its internals too (`fs.get_metadata`,
`fs.read_file`, auth, MCP refresh): one prompt made ~11,500 spans in 540
traces. That's still only ~1 MB. For flame graphs, filter on the
turn and tool spans. If it grows too much, set `trace_exporter = "none"`; the
events and metrics cover usage.

Left at their defaults, on purpose: `log_agent_responses`, `log_sse_deltas`
and `log_guardian_assessments` (reply text and streaming chunks: large, and the
same privacy concern), plus `span_attributes` and `tracestate`.

**Telling the sources apart:** Codex has one config, so it needs no
`agent.config` label. Its `service.name` says which surface ran it:
`codex_exec` for `codex exec`, and others for the interactive CLI and the
ChatGPT app. Claude Code uses `service.name=claude-code`, plus `agent.config`.

Checked against codex-cli 0.167.0 (the build bundled in the ChatGPT app):
- The block above loads (`codex mcp list` with it in a scratch `CODEX_HOME`),
  and a bad exporter name fails with "unknown variant".
- A `codex exec` run sent a `codex_exec` event to SigNoz.

To turn Codex telemetry off, delete the `[otel]` section, or set the three
exporters to `"none"`.

## Antigravity CLI settings

Antigravity's docs cover only a "share usage data with Google" switch in
`/config`, and `settings.json` has no telemetry key. The `agy` binary (1.5.25)
does read its own `ANTIGRAVITY_OTEL_*` environment variables, an OpenTelemetry
Go SDK. `64-observability.zsh` exports them, so every `agy` started from zsh
reports to SigNoz:

| Variable | Value | Why |
|---|---|---|
| `ANTIGRAVITY_OTEL_ENABLED` | `true` | The main switch |
| `ANTIGRAVITY_OTEL_EXPORTER_OTLP_ENDPOINT` | `http://localhost:4318` | SigNoz's OTLP/HTTP port |
| `ANTIGRAVITY_OTEL_EXPORTER_OTLP_PROTOCOL` | `http/protobuf` | |
| `ANTIGRAVITY_OTEL_EXPORTER_OTLP_INSECURE` | `true` | Plain HTTP to localhost |
| `ANTIGRAVITY_OTEL_TRACES_EXPORTER` | `otlp` | Traces; log events go to the same endpoint |
| `ANTIGRAVITY_OTEL_SERVICE_NAME` | `antigravity-cli` | |
| `ANTIGRAVITY_OTEL_RESOURCE_ATTRIBUTES` | `agent.config=antigravity` | Same label as the Claude configs, for the cross-agent panels |

Checked 2026-12-08 with one `agy -p` run (it hit the quota limit, so no
tokens were used), which sent:
- **Traces:** start-up phases (`set up clients`, `post-auth init` …), `create
  cascade`, `cascade send`, and a span per step (`step CORTEX_STEP_TYPE_*`).
- **Log events:**
  - `antigravity.gen_ai.usage`: `gen_ai.request.model`/`response.model`,
    `gen_ai.usage.input_tokens`/`output_tokens`/`cache_read.input_tokens`/
    `cache_creation.input_tokens`, `antigravity.usage.thinking_output_tokens`,
    `gen_ai.server.time_to_first_token_ms`;
  - `antigravity.step.completed`: step type, status, source, duration;
  - `antigravity.execution.completed`: termination reason, generator calls, duration;
  - `antigravity.hook` and `antigravity.error`.

  All carry `gen_ai.conversation.id`.

There's no prompt or reply text, and no cwd or repo field. There are no metrics
either; token counts come from the `antigravity.gen_ai.usage` events.

Because these variables aren't documented, an `agy` update can rename or drop
them. If Antigravity data stops arriving after an update, search the new
binary for them: `strings ~/.local/bin/agy | grep -o 'ANTIGRAVITY_OTEL_[A-Z_]*' | sort -u`.
To turn it off, set `ANTIGRAVITY_OTEL_ENABLED=false` in `~/.zshrc.local`.

## Cursor app

Cursor (the IDE app; checked with 3.32.25) has no OpenTelemetry export, and its
docs site redirected to an unrelated host. It does run **hooks** for agent
events, and their payloads were read from the app's own code. So the collector
is a hook: `DotFiles/config/cursor/otel-hook.sh`, deployed to
`~/.config/cursor/`. It turns each event into one OTLP log record for SigNoz
(`service.name=cursor`, `agent.config=cursor`, `event.name=cursor.<hook>`).

| Hook | What's kept |
|---|---|
| `stop` (end of each agent turn) | `model`, `model.id`, `status` (`completed`/`aborted`/`error`), `loop_count`, `input_tokens`, `output_tokens`, `cache_read_tokens`, `cache_write_tokens`, `reasoning_tokens`, `raw_cost_cents` (Cursor's list-price estimate), `charged_cents`, `cost_source` |
| `beforeSubmitPrompt` | that a prompt was sent (it's counted; the text is dropped) |
| `sessionStart` / `sessionEnd` | `reason`, `final_status`, `duration_ms` |
| `subagentStop` | `subagent_type`, `status`, `duration_ms`, `tool_call_count` |
| `afterShellExecution` / `afterMCPExecution` / `afterFileEdit` | that a tool ran |

Every record also carries `conversation.id`, `generation.id`, `cursor.version`
and `project` (the last folder of the first workspace root), so Cursor data
has per-project names.

**Never sent:** prompt text, replies, attachments, shell commands, tool output
or file contents. The script uses an allow-list of fields, and a test with a
sample prompt confirmed that its text isn't stored.

**It never slows Cursor down:** Cursor waits for hooks, so the script replies at
once (`{}`, or `{"continue": true}` before a prompt) and sends in the
background with a 1-second timeout. A missing SigNoz is ignored. Apps start
hooks with a minimal PATH, so `jq` and `curl` are called by full path. A run
takes about 0.1 s.

**Setup:** deploy the dotfiles, then copy the hook list into place (Cursor
watches the file, so no restart is needed):
`cp ~/.config/cursor/hooks.json ~/.cursor/hooks.json`. If you already have a
`~/.cursor/hooks.json`, merge the `hooks` entries instead. To pause sending,
set `CURSOR_OTEL=off` in the hook command's environment, or remove the file.
Cursor also runs Claude Code's hooks from `~/.claude/settings.json` (its
"third-party hooks").

Dashboards: ai-usage → **Which agent** (usage by agent, output tokens and
prompts per day by agent) and **Cursor** (by model, by project). Alert:
`cursor-turn-error.json`.

## What you'll find in SigNoz

- **Metrics** (Dashboards → New panel):
  - `claude_code.cost.usage` (USD) and `claude_code.token.usage` (`type`:
    input/output/cacheRead/cacheCreation), by `model`, `agent.config` and repo;
  - `claude_code.session.count`, `claude_code.active_time.total`
    (`type` user/cli);
  - `claude_code.lines_of_code.count`, `claude_code.commit.count`,
    `claude_code.pull_request.count`;
  - `claude_code.code_edit_tool.decision`: accept/reject per tool and
    language.
- **Logs / events** (Logs explorer, filter `event.name`):
  - `claude_code.api_request`: cost, tokens and latency per call;
  - `claude_code.tool_result`: tool, duration, success, plus the command or
    MCP name;
  - `claude_code.tool_decision`: what you approved or rejected;
  - `claude_code.api_error`, `claude_code.api_refusal`;
  - `claude_code.user_prompt`: length only.
- **Traces** (Traces explorer → a trace → flame graph):
  - `claude_code.interaction` per prompt, with `claude_code.llm_request` and
    `claude_code.tool` children;
  - `tool.blocked_on_user`, the time waiting for your approval, is visible
    separately from `tool.execution`.

- **toolshelf** (`service.name=toolshelf`):
  - **Traces:** `toolshelf.run` contains `toolshelf.check`, then
    `sandbox.prepare` and `sandbox.exec` (or the `docker.*` phases). Group by
    `agent.client` (which app ran it), `agent.config`, `toolshelf.command.name`
    (mvn, pnpm …), `toolshelf.project` or `process.exit.code`.
  - **RED metrics for free:** SigNoz's collector turns spans into
    `signoz_calls_total` and `signoz_latency` per operation. That gives a rate,
    errors and duration for every phase without any metrics code in toolshelf.
  - **Logs:** `toolshelf.blocked`, which rule stopped which command, linked to
    the run's trace. The guard hook's blocks (Claude Code's own Bash) are
    still only in `blocked.jsonl`, so `toolshelf_report` shows both.

## Keeping history (2026-12-19)

SigNoz deletes raw data after its retention period. Until Dec 2026 that was
15 days for logs and traces and 30 for metrics, so logs and traces from before
4 Dec 2026 are gone. Three things keep the history:

**1. Retention: 90 days.** Set it in SigNoz itself, so its own records agree:
Settings → **General** (`http://localhost:18080/settings`): set **Total
Retention Period** to 90 days in each of the Metrics, Traces and Logs rows,
and save each row. The page calls `POST /api/v2/settings/ttl`
(logs) and `/api/v1/settings/ttl` (traces, metrics). The cost is disk only:
everything stored was about 350 MB, and ClickHouse's memory is capped
separately (the casting: 2.5 GB, a 512 MB mark cache).

The casting also turns off ClickHouse's own monitoring tables (`metric_log`,
`trace_log`, `text_log` and five more), which SigNoz never reads. In Dec 2026
merging `metric_log` alone took ~70% of a CPU core around the clock.
`query_log` and `part_log` stay for debugging. Check what ClickHouse spends
on merges in the last hour:

```sh
docker exec signoz-telemetrystore-clickhouse-0-0 clickhouse-client -q "
  SELECT database, table, count() merges, round(sum(duration_ms)/1000) secs
  FROM system.part_log
  WHERE event_time > now() - 3600 AND event_type = 'MergeParts'
  GROUP BY 1, 2 ORDER BY secs DESC LIMIT 5"
```

Logs keep each row's retention in a `_retention_days` column, set when the
row arrives (15 before the change). After changing the setting, check that
older rows moved too:

```sql
SELECT _retention_days, count() FROM signoz_logs.logs_v2 GROUP BY 1
```

They don't: the setting changes only the column's default, for new rows
(checked 2026-12-19: 245,545 rows still at 15). `_retention_days` is part of
the partition key, so `ALTER … UPDATE` is refused ("Cannot UPDATE key
column"). Instead, copy the old rows with 90 and then delete the 15-day ones,
in both logs tables. Run `obs_backup` first. In
`docker exec -it signoz-telemetrystore-clickhouse-0-0 clickhouse-client`:

```sql
INSERT INTO signoz_logs.logs_v2 SELECT * REPLACE (90 AS _retention_days) FROM (SELECT * FROM signoz_logs.logs_v2 WHERE _retention_days = 15);
INSERT INTO signoz_logs.logs_v2_resource SELECT * REPLACE (90 AS _retention_days) FROM (SELECT * FROM signoz_logs.logs_v2_resource WHERE _retention_days = 15);
-- check: each table now has as many 90 rows as 15 rows
SELECT _retention_days, count() FROM signoz_logs.logs_v2 GROUP BY 1;
ALTER TABLE signoz_logs.logs_v2 DELETE WHERE _retention_days = 15 SETTINGS mutations_sync = 2;
ALTER TABLE signoz_logs.logs_v2_resource DELETE WHERE _retention_days = 15 SETTINGS mutations_sync = 2;
```

The filter must stay in the subquery: the `REPLACE` alias also applies in a
`WHERE` next to it, which would then match nothing. For up to an hour the
rollups may count those days twice; their next refresh fixes it.

**2. Daily rollups, kept for good** (`obs_rollups`;
`DotFiles/config/signoz/rollups/`).
- **What:** three ClickHouse tables in the database `rollup`, one row per IST
  day and dimension set, with no TTL. They take a few MB a year.

  | Table | One row per | Holds |
  |---|---|---|
  | `usage_daily` | agent × repo/project × model × event | events, prompts, model calls, input/output/cache tokens, cost, sessions |
  | `tools_daily` | agent × project × tool | calls, successes, total time. Tools are named like `claude_tools.sql`: `mcp:<server>/<tool>`, `bash:<program>` |
  | `toolshelf_daily` | app × config × project × tools × mode | runs, failures, total time |

  The mapping is the dashboards' own (`usage_by_agent.sql`), so totals match:
  checked 2026-12-19, every agent's events and cost over 7 days were equal.
- **Refresh:** refreshable materialized views recompute the last 3 whole IST
  days every hour, inside ClickHouse, so a sleeping Mac or a missed command
  loses nothing. The tables are `ReplacingMergeTree`: a recomputed day replaces
  the old row, but only after a merge, so **read them with `FINAL`**:

  ```sql
  SELECT day, agent, sum(cost_usd), sum(output_tokens) FROM rollup.usage_daily FINAL GROUP BY ALL ORDER BY day
  ```
- **The first run** fills every day still stored:
  - From logs and traces, starting the day after the first stored day (that
    day may be partial, because retention drops whole parts).
  - For the earlier days, from Claude Code's metrics: cost, tokens and sessions
    per config, repo and model (`source = 'metrics'`, no prompt counts). On
    2026-12-19 that covered 19 Nov → 4 Dec. Metrics expire too, so run
    `obs_rollups` soon after deploying.
- **Refill:** `obs_rollups --backfill` refills every day still stored, for
  example after more than 3 days without SigNoz.
- **`sessions`** counts distinct sessions within one row, so don't sum it
  across rows.

**3. Backup and restore** (`obs_backup`, `obs_restore`, in `64-observability.zsh`).
- **What a backup holds:**
  - `clickhouse.zip`: ClickHouse's own `BACKUP` of every `signoz_*` database
    plus `rollup`, consistent while running. It goes to the `backups` disk set
    up in the casting, and is then copied out.
  - `postgres.dump`: `pg_dump` of SigNoz's account, dashboards, alerts and
    channels.
  - `BACKUP_INFO`: the image pins and database list.
  - `row_counts.tsv` and the casting.
- **Where it goes:** `~/.local/share/signoz/backups/signoz-<ts>/`, then
  copied into each folder in `$OBS_BACKUP_DIRS`. That list is empty until
  you set it in `~/.zshrc.local`, for example
  `OBS_BACKUP_DIRS=(~/Personal/Backups/signoz /Volumes/Backup/signoz)`.
  - **iCloud the way the rest of `~/Personal` works:** make the folder in
    iCloud Drive, symlink it into `~/Personal`, and list the local path.
    `obs_backup` writes through the symlink, so the files land in iCloud. The
    other way round fails: iCloud doesn't sync a symlink placed inside it.
  - A folder on a disk that isn't plugged in (`/Volumes/<disk>` missing) is
    skipped with a note; any other missing folder is created.
  - The newest `$OBS_BACKUP_KEEP` backups (default 8, about 330 MB each in
    Dec 2026) are kept in each place.
- **Restore** (same Mac, or a new one):
  1. Deploy the dotfiles, then `costart`.
  2. `obs_forge && obs_start`. The pinned images give the same ClickHouse
     version; `obs_restore` refuses a backup from a different one.
  3. `obs_restore <folder>`. No need to create an account first: Postgres is
     restored too. It:
     - stops the ingester and the UI, and saves the current data inside
       ClickHouse as a safety net;
     - drops each backed-up database with `SYNC`, so Keeper forgets its
       replicas, and restores it;
     - restores Postgres;
     - compares row counts with the backup and starts the services again.

     If the ClickHouse restore fails, it puts the safety-net copy back, so
     nothing is lost. Log in with your old account.
- **Test:** `zsh -f tests/signoz/history-test.zsh` (Colima running, about a
  minute). It runs a throwaway Keeper, ClickHouse and Postgres from the pinned
  images on an internal network, with stand-in SigNoz tables. It checks the
  rollup numbers, refreshes, backup copies and pruning, a full restore, and a
  failed restore that leaves the data as it was.

## Notes

- **When SigNoz isn't running,** exports fail quietly and Claude Code works
  normally; that period's data is lost.
- **Volume** is small: metrics every 15 s, plus a handful of events and spans
  per prompt.
- **Privacy:** nothing leaves the Mac. SigNoz's own stats reporter and
  analytics are off (see the casting). The data sits in the Docker volumes
  `signoz-*`. Bash commands go into tool events (`OTEL_LOG_TOOL_DETAILS`), so a
  secret typed into a command line would be stored too, which is one more
  reason never to put secrets in commands.
- **Source of truth for these names:**
  [Claude Code monitoring docs](https://code.claude.com/docs/en/monitoring-usage),
  checked 2026-11-13.
