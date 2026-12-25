// build.mjs — the dashboards, once, for each backend.
//
//   node build.mjs                writes signoz/*.json and openobserve/*.json
//   node build.mjs openobserve    one backend only
//
// The panel list below is backend-neutral: a type, title, description, unit
// and a query name. Each backend renders it its own way:
//   signoz       schema v6 (SigNoz v0.149): ClickHouse SQL from sql/signoz/<name>.sql,
//                or a builder query given in the panel (metrics, toolshelf traces).
//                Import: Dashboards → New dashboard → Import JSON.
//   openobserve  dashboard v8 (OpenObserve 1.3): SQL from sql/openobserve/<name>.sql
//                (or the panel's `oo` name). Its first line says what the panel
//                plots:   -- oo: type=logs|traces|metrics x=a[,b] breakdown=c y=d[,e]
//                Sections become tabs. Push: toolshelf telemetry_config put, or
//                Dashboards → Import in the UI.
// Every SQL file was run against this machine's data first; the OpenObserve
// ones were compared with SigNoz's numbers (Docs/ObservabilityDashboards.md).
// Panel ids come from dashboard + title, so a rebuilt file keeps them.

import { createHash } from "node:crypto";
import { mkdirSync, readFileSync, writeFileSync } from "node:fs";
import { dirname, join } from "node:path";
import { fileURLToPath } from "node:url";

const HERE = dirname(fileURLToPath(import.meta.url));
const read = (backend, name) => readFileSync(join(HERE, "sql", backend, `${name}.sql`), "utf-8").trim();
const hash = (...parts) => createHash("sha1").update(parts.join("\u0000")).digest("hex");

// --- SigNoz builder queries (used where SigNoz's own builder beats SQL) -----------

const field = (name, fieldContext = "", fieldDataType = "") => ({ fieldContext, fieldDataType, name, signal: "" });
const resource = (name) => field(name, "resource", "string");

/** A metrics builder query: Increase over time, Sum across series */
const metric = (metricName, groupBy, legendFormat, name = "A") => ({
  type: "builder_query",
  spec: {
    aggregations: [{ metricName, spaceAggregation: "sum", temporality: "", timeAggregation: "increase" }],
    disabled: false,
    filter: { expression: "" },
    groupBy,
    legend: legendFormat,
    name,
    signal: "metrics",
    source: "",
  },
});

/** A traces builder query with an aggregation expression */
const traces = (expression, filter, { groupBy = [], legendFormat = "", name = "A", disabled = false } = {}) => ({
  type: "builder_query",
  spec: {
    aggregations: [{ expression }],
    disabled,
    filter: { expression: filter },
    ...(groupBy.length ? { groupBy } : {}),
    legend: legendFormat,
    name,
    signal: "traces",
    source: "",
  },
});

const formula = (expression, legendFormat, name = "F1") => ({
  type: "builder_formula",
  spec: { disabled: false, expression, legend: legendFormat, name },
});

// Root spans only. Not `name = 'toolshelf.run'`: the v5 filter rejects `name` ("key `name` not found").
// toolshelf.mode is set on toolshelf.run spans and on nothing else.
const TS_RUNS = "service.name = 'toolshelf' AND toolshelf.mode EXISTS";

// --- the panels ---------------------------------------------------------------------
// p(type, title, description, query, unit, opts)
//   type   time_series | bar | number | table
//   query  name of sql/<backend>/<query>.sql
//   unit   usd | count | ms | s | percent (number and chart panels)
//   opts   legend: SigNoz legend format · signoz: builder queries instead of SQL ·
//          oo: another OpenObserve file · ooUnit: when the OpenObserve query returns
//          another unit · note: added to the description for OpenObserve only

const p = (type, title, description, query, unit = "count", opts = {}) => ({ type, title, description, query, unit, ...opts });

const dashboards = {
  "ai-usage": {
    name: "AI usage: spend, tokens, work",
    description:
      "Claude Code (claude / myclaude), Codex, Antigravity and Cursor: which one you use, cost, tokens, cache, prompts, active time, API latency. " +
      "Cost is Claude Code's cost_usd (and Cursor's list-price estimate, when it sends one); Codex and Antigravity report tokens only. Days are IST. " +
      "Built by DotFiles/config/dashboards/build.mjs.",
    tags: ["ai", "claude-code", "codex", "antigravity", "cursor"],
    sections: [
      ["Which agent", [
        [p("table", "Usage by agent", "claude, myclaude, codex, antigravity and cursor over the range: active IST days, prompts (and share), sessions, model calls, tokens (input excludes cache reads for all), output share, est. cost (Claude's cost_usd and Cursor's list-price estimate only).", "usage_by_agent"), 12],
        [p("bar", "Output tokens per day by agent", "Per IST day, stacked by agent: how much work each one did.", "output_tokens_per_day_by_agent", "count", { legend: "{{agent}}" }), 6],
        [p("bar", "Prompts per day by agent", "Per IST day, stacked by agent: how often you asked each one.", "prompts_per_day", "count", { legend: "{{source}}" }), 6],
      ]],
      ["Spend", [
        [p("number", "Cost today (IST)", "Claude Code cost since midnight IST.", "cost_today", "usd", { note: "Within the selected range: pick at least 'Today'." }), 3],
        [p("number", "Cost in range", "Claude Code cost in the selected time range.", "cost_range", "usd"), 3],
        [p("number", "Prompts in range", "Prompts typed into Claude Code, Codex, Antigravity and Cursor.", "prompts_range"), 3],
        [p("number", "Sessions in range", "Claude Code sessions plus Codex, Antigravity and Cursor conversations with at least one prompt.", "sessions_range"), 3],
        [p("bar", "Cost per day by config", "One bar per IST day, stacked by agent.config.", "cost_per_day", "usd", { legend: "{{agent_config}}" }), 6],
        [p("time_series", "Cost over time (metric)", "claude_code.cost.usage by agent.config. Trails the events by up to 15 s.", "cost_over_time", "usd", {
          signoz: [metric("claude_code.cost.usage", [resource("agent.config")], "{{agent.config}}")] }), 6],
        [p("table", "Cost by model", "Requests, total and average cost per model and config.", "cost_by_model"), 6],
        [p("table", "Cost by repository", "Where the money goes, per repo (vcs.repository.name).", "cost_by_repo"), 6],
        [p("table", "Models per project", "Which model each project used: share of the project's requests, cost and output tokens.", "model_by_project"), 12],
        [p("table", "Codex by project", "Codex sends no repo name: project = last folder of the cwd on its sampling spans, joined by conversation id. client cli = Codex CLI. (unknown) = conversations with no sampling span, usually empty ones.", "codex_by_project", "count", {
          ooTitle: "Codex by client", ooDescription: "Conversations, prompts, tool calls and tokens per client (cli = Codex CLI, app = the ChatGPT/Codex app). The project needs Codex's spans, which OpenObserve doesn't keep." }), 12],
      ]],
      ["claude vs myclaude", [
        [p("table", "Usage rate by config", "Per active day (IST). api_equiv_usd is Claude Code's cost_usd: what the API would charge, not what the plan bills.", "config_compare"), 12],
        [p("time_series", "Output tokens per 5 hours", "Tumbling 5-hour IST blocks: a rough view of the plans' 5-hour usage windows (the real windows start at your first message).", "usage_per_5h", "count", { legend: "{{agent_config}}" }), 6],
        [p("table", "Cost by hour of day (IST)", "When each config is used.", "cost_by_hour_of_day"), 6],
        [p("table", "Rate-limit hits", "Each 'would exceed your rate limit' error, with that config's usage in the 5 hours before it: what the plan allowed.", "rate_limit_hits", "count", {
          note: "Only requests inside the selected range count: start the range 5 h earlier for exact numbers." }), 12],
      ]],
      ["Tokens", [
        [p("time_series", "Claude tokens by type", "claude_code.token.usage by type and agent.config.", "claude_tokens_by_type", "count", {
          signoz: [metric("claude_code.token.usage", [field("type"), resource("agent.config")], "{{type}} · {{agent.config}}")] }), 6],
        [p("time_series", "Codex tokens by type", "Codex tokens by type and model.", "codex_tokens_by_type", "count", {
          signoz: [metric("codex.turn.token_usage.sum", [field("token_type"), field("model")], "{{token_type}} · {{model}}")] }), 6],
        [p("table", "Prompt cache by config", "cache_hit_pct = cache reads / all input. A drop means something keeps breaking the cache.", "cache_hit"), 12],
      ]],
      ["Work", [
        [p("time_series", "Active time", "claude_code.active_time.total: user = you typing, cli = Claude working.", "active_time", "s", {
          signoz: [metric("claude_code.active_time.total", [resource("agent.config"), field("type")], "{{agent.config}} · {{type}}")] }), 12],
        [p("table", "API latency by model", "p50/p95 request duration and time to first token (ms).", "api_latency"), 12],
      ]],
      ["Antigravity", [
        [p("table", "Antigravity by model", "Model calls and tokens from antigravity.gen_ai.usage events (agy sends no metrics, and no cost). Models are Antigravity's own IDs. ttft = time to first token.", "antigravity_by_model"), 12],
        [p("bar", "Antigravity tokens per day", "Per IST day: input, cache_read, output and thinking tokens.", "antigravity_tokens_per_day", "count", { legend: "{{type}}" }), 6],
        [p("table", "Antigravity steps", "Agent steps (antigravity.step.completed): count, not finished, p50/p95 duration (ms).", "antigravity_steps"), 6],
        [p("table", "Antigravity tools", "Tool calls (antigravity.tool.execution): count, not finished, p50/p95 duration (ms), conversations.", "antigravity_tools"), 6],
        [p("table", "Antigravity errors", "CLI errors (e.g. an MCP server that failed to start) and failed model calls (e.g. quota reached).", "antigravity_errors"), 6],
      ]],
      ["Cursor", [
        [p("table", "Cursor by model", "Agent turns from Cursor's stop hook (DotFiles/config/cursor/otel-hook.sh): turns, errors, aborted, tokens, Cursor's list-price estimate and what it says it charged.", "cursor_by_model", "count", {
          note: "No cost columns: the hook has never received Cursor's cost estimate." }), 12],
        [p("table", "Cursor by project", "Per workspace folder: prompts, conversations, agent turns, tool calls (shell, MCP, file edits), output tokens.", "cursor_by_project"), 12],
      ]],
    ],
  },

  // The opening dashboard: what you spend, where, and how full the context is.
  // OpenObserve only for now (no SigNoz SQL). Sections marked `personal` need
  // this Mac's setup (permission rules, hooks) and stay out of the teammate kit.
  "ai-spend": {
    name: "AI spend & context",
    backends: ["openobserve"],
    description:
      "Claude Code: cost in USD per project and model, how full each request's context is, the prompt cache, and how long tool calls wait for a decision. " +
      "Project = the git repo Claude reports, else the folder's row in the project_lookup enrichment table, else the folder's name. Days are IST. " +
      "Built by DotFiles/config/dashboards/build.mjs.",
    tags: ["ai", "claude-code", "cost"],
    sections: [
      ["Spend", [
        [p("number", "Cost today (IST)", "Claude Code cost since midnight IST.", "cost_today", "usd", { note: "Within the selected range: pick at least 'Today'." }), 3],
        [p("number", "Cost in range", "Claude Code cost in the selected time range.", "cost_range", "usd"), 3],
        [p("number", "Cost per active day", "Cost in range ÷ IST days with at least one request.", "sc_cost_per_active_day", "usd"), 3],
        [p("number", "Requests in range", "Model calls (api_request events).", "sc_requests_range"), 3],
        [p("bar", "Cost per day by model", "Per IST day, stacked by model.", "sc_cost_per_day_by_model", "usd"), 6],
        [p("bar", "Cost per day by project", "Per IST day: the 8 costliest projects in the range, the rest as (other).", "sc_cost_per_day_by_project", "usd"), 6],
        [p("table", "Project × model", "Where the money goes: requests, cost, $ per request, share of spend, output tokens, cache hit and median context per project and model.", "sc_project_model"), 12],
        [p("bar", "Cost per day by config", "Per IST day, stacked by agent.config (claude, myclaude …).", "cost_per_day", "usd"), 12],
      ]],
      ["Context", [
        [p("table", "Context by model", "Context = input + cache read + cache write tokens per request (k = thousands). pct_over_half / pct_over_80 = share of requests above 50% / 80% of the model's window.", "sc_context_by_model"), 12],
        [p("time_series", "Context per day", "Median and 95th percentile context per request (k tokens), per IST day.", "sc_context_per_day"), 6],
        [p("table", "Prompt cache by config", "cache_hit_pct = cache reads / all input. Cached tokens cost about a tenth; a drop means something keeps breaking the cache.", "cache_hit"), 6],
        [p("table", "Context by project", "Projects whose sessions carry the most context. A high p95 with a low cache hit is the costliest mix.", "sc_context_by_project"), 12],
      ]],
      ["Limits", [
        [p("table", "Rate-limit hits", "Each 'would exceed your rate limit' error, with that config's usage in the 5 hours before it.", "rate_limit_hits", "count", {
          note: "Only requests inside the selected range count: start the range 5 h earlier for exact numbers." }), 12],
      ]],
      ["Waiting", [
        [p("bar", "Hours waiting for a decision", "Per IST day: time tool calls waited for you vs for rules, hooks and auto mode (claude_code.tool.blocked_on_user spans). Each wait counts at most 10 minutes.", "sc_wait_per_day", "count"), 12],
        [p("table", "Tools that asked you", "How often each tool stopped for your approval and how long it waited. The top rows are candidates for an allow rule.", "sc_wait_by_tool"), 6],
        [p("table", "Who decided", "Share of tool calls approved or rejected by config rules (and auto mode), hooks, or you, with how long each took.", "sc_decisions"), 6],
      ], { personal: true }],
    ],
  },

  "ai-tools": {
    name: "AI tools: what agents use",
    description:
      "Tools and MCP calls in Claude Code and Codex, with success rates, durations and approval decisions. " +
      "Built by DotFiles/config/dashboards/build.mjs.",
    tags: ["ai", "tools", "mcp"],
    sections: [
      ["Usage", [
        [p("time_series", "Tool calls per hour", "tool_result events by agent.", "tool_calls_over_time", "count", { legend: "{{source}}" }), 12],
        [p("table", "Claude Code tools", "bash:<program> and mcp:<server>/<tool> are split out of Bash and mcp_tool.", "claude_tools"), 12],
        [p("table", "MCP calls by server", "Across Claude Code and Codex.", "mcp_by_server"), 6],
        [p("table", "Codex tools", "Codex logs no output (tool_result.max_bytes = 0).", "codex_tools"), 6],
        [p("table", "Tool approvals", "Claude Code tool_decision: accepted or rejected, and by whom (config rule, hook, you).", "tool_decisions"), 12],
      ]],
    ],
  },

  toolshelf: {
    name: "toolshelf: agent runs",
    description:
      "Every toolshelf run (sandbox or docker) as a trace: what agents run, where time goes, what fails or is blocked. " +
      "Built by DotFiles/config/dashboards/build.mjs.",
    tags: ["toolshelf", "sre"],
    sections: [
      ["Overview", [
        [p("number", "Runs", "toolshelf.run spans in range.", "ts_runs", "count", { signoz: [traces("count()", TS_RUNS)] }), 3],
        [p("number", "Failed %", "Runs with an error status (non-zero exit, timeout, blocked).", "ts_failed_pct", "percent", { signoz: [
          traces("countIf(has_error = true)", TS_RUNS, { name: "A", disabled: true }),
          traces("count()", TS_RUNS, { name: "B", disabled: true }),
          formula("(A/B)*100", "failed %"),
        ] }), 3],
        [p("number", "p95 run time", "95th percentile of toolshelf.run duration.", "ts_p95", "ns", { ooUnit: "ms", signoz: [traces("p95(duration_nano)", TS_RUNS)] }), 3],
        [p("number", "Blocked", "Blocklist hits through run (the Claude hook's are in blocked.jsonl).", "ts_blocked_count"), 3],
        [p("time_series", "Runs by agent", "Count of runs per agent.client.", "ts_runs_by_agent", "count", { signoz: [
          traces("count()", TS_RUNS, { groupBy: [resource("agent.client"), resource("agent.config")], legendFormat: "{{agent.client}} {{agent.config}}" }),
        ] }), 6],
        [p("time_series", "p95 time per phase", "Hourly p95 of each span (check, prepare, exec, docker.*), in ms.", "ts_phase_p95_over_time", "ms", { legend: "{{phase}}" }), 6],
      ]],
      ["Breakdown", [
        [p("table", "Runs by program", "Grouped by the command's first program.", "ts_runs_by_program"), 12],
        [p("table", "Time per phase", "toolshelf's own overhead = toolshelf.run minus sandbox.exec / docker.exec.", "ts_phases"), 6],
        [p("table", "Runs by project", "Projects and tool versions agents built.", "ts_runs_by_project"), 6],
      ]],
      ["Problems", [
        [p("table", "Failed runs", "Newest first. run_id = the log at ~/.local/state/toolshelf/runs/<run_id>.log.", "ts_failed_runs"), 12],
        [p("table", "Blocked commands", "Which rule stopped which command.", "ts_blocked", "count", {
          note: "OpenObserve shows the rule (from the event's text); the command is in Failed runs." }), 12],
      ]],
    ],
  },
};

// --- SigNoz (schema v6) ---------------------------------------------------------------

function signozDashboard(slug, d) {
  const uuid = (...parts) => {
    const h = hash(...parts);
    return `${h.slice(0, 8)}-${h.slice(8, 12)}-5${h.slice(13, 16)}-a${h.slice(17, 20)}-${h.slice(20, 32)}`;
  };
  const unitOf = { usd: "currencyUSD", count: "short", ms: "ms", s: "s", ns: "ns", percent: "percent" };
  const visualization = { timePreference: "global_time" };
  const legend = { customColors: null, mode: "list", position: "bottom" };
  const axes = { isLogScale: false, softMax: null, softMin: null };
  const plugins = {
    time_series: (unit) => ({
      kind: "signoz/TimeSeriesPanel",
      spec: {
        axes,
        chartAppearance: { fillMode: "none", lineInterpolation: "spline", lineStyle: "solid", showPoints: false, spanGaps: { fillLessThan: "", fillOnlyBelow: false } },
        formatting: { decimalPrecision: "2", unit },
        legend,
        thresholds: null,
        visualization: { ...visualization, fillSpans: false },
      },
    }),
    bar: (unit) => ({
      kind: "signoz/BarChartPanel",
      spec: { axes, formatting: { decimalPrecision: "2", unit }, legend, thresholds: null, visualization: { ...visualization, fillSpans: false, stackedBarChart: true } },
    }),
    number: (unit) => ({ kind: "signoz/NumberPanel", spec: { formatting: { decimalPrecision: "2", unit }, thresholds: null, visualization } }),
    table: () => ({ kind: "signoz/TablePanel", spec: { formatting: { columnUnits: {}, decimalPrecision: "2" }, thresholds: null, visualization } }),
  };
  // time_series and bar return series; number and table return scalars
  const requestKind = { time_series: "time_series", bar: "time_series", number: "scalar", table: "scalar" };
  const ch = (q) => ({
    type: "clickhouse_sql",
    spec: { name: "A", query: read("signoz", q.query), disabled: false, ...(q.legend ? { legend: q.legend } : {}) },
  });

  const panels = {};
  const layouts = [];
  for (const [title, row] of d.sections) {
    const items = [];
    let x = 0, y = 0, rowHeight = 0;
    for (const [q, width] of row) {
      const height = q.type === "number" ? 3 : 6;
      if (x + width > 12) { x = 0; y += rowHeight; rowHeight = 0; }
      const id = uuid(slug, title, q.title);
      panels[id] = {
        kind: "Panel",
        spec: {
          display: { name: q.title, description: q.description },
          plugin: plugins[q.type](unitOf[q.unit] ?? ""),
          queries: [{ kind: requestKind[q.type], spec: { plugin: { kind: "signoz/CompositeQuery", spec: { queries: q.signoz ?? [ch(q)] } } } }],
        },
      };
      items.push({ content: { $ref: `#/spec/panels/${id}` }, height, width, x, y });
      x += width;
      rowHeight = Math.max(rowHeight, height);
    }
    layouts.push({ kind: "Grid", spec: { display: { title }, items } });
  }
  return {
    schemaVersion: "v6",
    name: slug,
    image: "/assets/Icons/eight-ball",
    // SigNoz wants tags as {key, value} objects (tagtypes.PostableTag), not strings;
    // null is what its own import sends for files without tags.
    tags: null,
    spec: { display: { name: d.name, description: d.description }, duration: "", layouts, panels, refreshInterval: "", variables: [] },
  };
}

// --- OpenObserve (dashboard v8) ---------------------------------------------------------

/** The `-- oo:` line of an OpenObserve query: stream type and the columns it plots. */
function ooHeader(name, sql) {
  const m = /^--\s*oo:(.*)$/m.exec(sql);
  if (!m) throw new Error(`sql/openobserve/${name}.sql: first line must be "-- oo: type=… x=… y=…"`);
  const h = { type: "logs", x: [], y: [], breakdown: [] };
  for (const [, k, v] of m[1].matchAll(/(\w+)=(\S+)/g)) h[k] = k === "type" ? v : v.split(",");
  if (!["logs", "traces", "metrics"].includes(h.type)) throw new Error(`${name}: type must be logs, traces or metrics`);
  return h;
}

/** The first stream the query reads: OpenObserve's panel wants one. */
const firstStream = (sql) => (/\bFROM\s+"([^"]+)"/i.exec(sql) ?? [])[1] ?? "";

function ooDashboard(slug, d) {
  // OpenObserve's grid is 192 wide; SigNoz's 12. Heights are in OpenObserve's row units.
  const W = 16;
  const typeOf = { time_series: "line", bar: "stacked", number: "metric", table: "table" };
  const unitOf = {
    usd: { unit: "custom", unit_custom: "USD" }, count: { unit: null, unit_custom: null },
    ms: { unit: "milliseconds", unit_custom: null }, s: { unit: "seconds", unit_custom: null },
    ns: { unit: "nanoseconds", unit_custom: null }, percent: { unit: "percent", unit_custom: null },
  };
  const col = (alias, color = null) => ({ label: alias, alias, column: alias, color, type: "custom", functionName: null, args: [] });

  const tabs = [];
  for (const [title, row] of d.sections) {
    const panels = [];
    let x = 0, y = 0, rowHeight = 0, i = 0;
    for (const [q, width] of row) {
      const name = q.oo ?? q.query;
      const sql = read("openobserve", name);
      const h = ooHeader(name, sql);
      const height = q.type === "number" ? 8 : q.type === "table" ? 20 : 16;
      if (x + width > 12) { x = 0; y += rowHeight; rowHeight = 0; }
      const description = [q.ooDescription ?? q.description, q.note].filter(Boolean).join(" ");
      panels.push({
        id: `Panel_ID${parseInt(hash(slug, title, q.title).slice(0, 7), 16) % 10000000}`,
        type: typeOf[q.type],
        title: q.ooTitle ?? q.title,
        description,
        config: {
          show_legends: true,
          legends_position: null,
          decimals: 2,
          ...unitOf[q.ooUnit ?? q.unit],
          // Tables show every column the query returns.
          ...(q.type === "table" ? { table_dynamic_columns: true, wrap_table_cells: false } : {}),
        },
        queryType: "sql",
        queries: [{
          query: sql,
          customQuery: true,
          vrlFunctionQuery: "",
          fields: {
            stream: firstStream(sql),
            stream_type: h.type,
            x: h.x.map((a) => col(a)),
            y: h.y.map((a) => col(a, "#5960b2")),
            z: [],
            breakdown: h.breakdown.map((a) => col(a)),
            filter: { filterType: "group", logicalOperator: "AND", conditions: [] },
          },
          config: { promql_legend: "", layer_type: "scatter", weight_fixed: 1, limit: 0, min: 0, max: 100, time_shift: [] },
        }],
        layout: { x: x * W, y, w: width * W, h: height, i: ++i },
        htmlContent: "",
        markdownContent: "",
      });
      x += width;
      rowHeight = Math.max(rowHeight, height);
    }
    tabs.push({ tabId: hash(slug, title).slice(0, 12), name: title, panels });
  }
  return {
    version: 8,
    title: d.name,
    description: d.description,
    role: "",
    owner: "",
    tabs,
    variables: { list: [], showDynamicFilters: true },
    defaultDatetimeDuration: { type: "relative", relativeTimePeriod: "7d", startTime: 0, endTime: 0 },
  };
}

// --- write -------------------------------------------------------------------------------

const render = { signoz: signozDashboard, openobserve: ooDashboard };
const only = process.argv[2];
if (only && !render[only]) {
  console.error(`usage: node build.mjs [${Object.keys(render).join("|")}]`);
  process.exit(2);
}
for (const backend of only ? [only] : Object.keys(render)) {
  mkdirSync(join(HERE, backend), { recursive: true });
  for (const [slug, d] of Object.entries(dashboards)) {
    if (d.backends && !d.backends.includes(backend)) continue;
    const out = render[backend](slug, d);
    writeFileSync(join(HERE, backend, `${slug}.json`), JSON.stringify(out, null, 2) + "\n");
    const n = d.sections.reduce((s, [, row]) => s + row.length, 0);
    console.log(`${backend}/${slug}.json: ${n} panels in ${d.sections.length} sections`);
  }
  // The teammate kit (Kits/openobserve-claude): ai-spend without the sections
  // that need this Mac's setup (permission rules, hooks, toolshelf).
  if (backend === "openobserve") {
    const d = dashboards["ai-spend"];
    const kit = {
      ...d,
      description: d.description.replace(/, and how long tool calls wait for a decision/, "").replace(/Built by .*/, "From the openobserve-claude kit."),
      sections: d.sections.filter(([, , opts]) => !opts?.personal),
    };
    mkdirSync(join(HERE, "openobserve-kit"), { recursive: true });
    writeFileSync(join(HERE, "openobserve-kit", "ai-spend.json"), JSON.stringify(ooDashboard("ai-spend", kit), null, 2) + "\n");
    console.log(`openobserve-kit/ai-spend.json: ${kit.sections.reduce((s, [, row]) => s + row.length, 0)} panels in ${kit.sections.length} sections`);
  }
}
