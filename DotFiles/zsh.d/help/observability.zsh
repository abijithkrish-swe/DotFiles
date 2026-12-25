# --- observability help module ------------------------------------------------
_devhelp_observability() {
cat <<'EOF2'
observability — OpenObserve (native) and SigNoz on Colima (local only)
=====================================================================

OpenObserve: native, started by launchd at login (64-openobserve.zsh)
  oo_setup       first run: asks the admin login once (never stored), makes the
                 collector's service account + token, installs both launchd agents
  oo_status      both services, memory, who holds 4317/4318, disk, token
  oo_start / oo_stop / oo_restart          (data kept; settings edits need oo_restart)
  oo_logs [oo|collector]                   follow a log (~/.local/state/openobserve/)
  oo_signoz_copy on|off|status             also send everything to SigNoz (14317)
  oo_new_token [--agents]   new token (asks the admin login); the old one stops working
  oo_setup --agent-token    toolshelf's key (~/.config/toolshelf/openobserve-agents):
                 agents use telemetry_query / _schema / _config through toolshelf
                 (queries; read and write dashboards and alerts; never delete)
  oo_uninstall   remove the launchd agents; data and token kept
  oo_signoz_export [dir]   SigNoz history (before OpenObserve's first record) → OTLP
                 batch files in ~/.local/share/openobserve-import/<time>/ (needs obs_start)
  oo_import [dir]          send them to OpenObserve with the collector's token;
                 resumable (sent files move to done/). Default: the newest export
  oo_lab_export [dir]      all of SigNoz for the home lab: personal.tar.gz (myclaude,
                 Codex, Cursor, Antigravity, toolshelf) + work-claude.tar.gz; prints
                 the rm command for the raw folders. Lab: untar, oo_import <folder>
  oo_claude_folders [--dry-run]   past Claude sessions' folders (from transcripts), so
                 dashboards can name projects that have no git remote
  oo_lookup [list | add <folder> <name> | init]   folder → project names (enrichment
                 table project_lookup; also in the UI: Pipelines → Enrichment tables)
  oo_alerts [list | setup | test | load]   alerts → Telegram: setup asks for the bot
                 token (hidden) and chat id once; load creates or updates the alerts
                 in ~/.config/openobserve/alerts/ (by name); test (after load) sends
                 a test message through the alerts-test alert
  UI http://localhost:5080 · data ~/.local/share/openobserve · 2 years kept
  Agents send to 127.0.0.1:4317 (gRPC) / 4318 (HTTP): the OpenTelemetry Collector
  adds the login (~/.config/secrets/openobserve-ingest) and splits logs and traces
  into one stream per agent: claude, codex, cursor, antigravity, toolshelf, other.
  Metrics: one stream per metric (claude_code_cost_usage …). Settings:
  ~/.config/openobserve/openobserve.env (127.0.0.1 only, no telemetry, memory caps).
  Switching over: deploy · obs_forge && obs_start (SigNoz moves to 14317/14318) ·
  oo_setup · oo_signoz_copy on (compare both) · later oo_signoz_copy off, obs_stop.

SigNoz

  obs_start      start (forges first if needed); waits for the UI
  obs_status     containers, UI and OTLP health, first-run hints
  obs_stop       stop, data kept        obs_down   remove containers, data kept
  obs_logs [s]   follow logs (e.g. obs_logs signoz-signoz-0)
  obs_forge      regenerate the compose files from the casting (after edits/upgrades)

History (Docs/Observability.md, "Keeping history")
  obs_rollups    create the daily rollups (rollup.* in ClickHouse; the first run fills
                 every day still stored); they refresh every hour on their own and
                 keep counts, tokens and cost per day after raw data expires
                 (--backfill: fill every day again)
  obs_backup     ClickHouse (BACKUP) + Postgres (pg_dump) → ~/.local/share/signoz/
                 backups/signoz-<ts>/, then copied to each folder in OBS_BACKUP_DIRS
                 (set in ~/.zshrc.local: a disk, or a folder symlinked into iCloud,
                 e.g. OBS_BACKUP_DIRS=(~/Personal/Backups/signoz)); keeps the newest 8
  obs_restore D  replace all SigNoz data with backup folder D (asks first; same
                 pinned images needed; a failed restore puts the old data back)
  New Mac: deploy, costart, obs_forge && obs_start, then obs_restore <folder>.
  Retention: Settings → General → Total Retention Period, 90 days for metrics, traces, logs.
  Read rollups with FINAL:  SELECT day, agent, sum(cost_usd) FROM rollup.usage_daily FINAL GROUP BY ALL

  UI   http://localhost:18080   (port: the patch at the end of the casting)
  OTLP  gRPC localhost:14317 · HTTP localhost:14318 (SigNoz's own; apps send to
        4317/4318, the collector above, which copies here with oo_signoz_copy on)

AI-usage telemetry (Claude Code → here): every setting and why, in
Docs/Observability.md. Change them in claude-settings.json → env, then
  sh install_copy.sh agents   and restart sessions.

First run: create the admin account in the UI. SigNoz only configures its
collector once an organization exists; until then 14317/14318 don't answer.

What runs (6 containers; ClickHouse capped at 2.5 GB by the casting)
  ingester          SigNoz's OpenTelemetry collector: receives OTLP, writes ClickHouse
  signoz            API + UI; also configures the collector over OpAMP (port 4320)
  clickhouse        column store for traces, metrics, logs (docker volume)
  clickhouse-keeper coordination for ClickHouse (like ZooKeeper)
  postgres          SigNoz's own metadata: users, dashboards, alerts
  migrator          one-shot schema migrations, exits when done

Files
  casting   ~/.config/signoz/casting.yaml  (repo: DotFiles/config/signoz/)
            every image pinned by digest; stats reporter + analytics OFF
  compose   ~/.local/share/signoz/pours/   generated by foundryctl; don't edit, re-forge
  data      docker volumes signoz-*        survive obs_stop/obs_down

Upgrade: in the casting, change tag AND digest of an image
  docker pull <image>:<tag>
  docker image inspect <image>:<tag> --format '{{index .RepoDigests 0}}'
then obs_forge && obs_start. Never use :latest (the collector's latest was an rc).

Learning: the three signals
  traces   one request as a tree of timed spans → flame graph / Gantt view in
           the trace explorer; find the slow step, not just the slow request
  metrics  numbers over time (counters, gauges, histograms) → dashboards, alerts;
           think rate(), p50/p95/p99, per-label breakdowns (model, tool, config)
  logs     events with attributes → search, and jump from a span to its logs
  RED      Rate, Errors, Duration per operation: the first dashboard for anything
  USE      Utilization, Saturation, Errors per resource (CPU, memory, disk)

Poke at it: send one span by hand
  curl --noproxy '*' -H 'Content-Type: application/json' \
    http://localhost:4318/v1/traces -d '{"resourceSpans":[{"resource":{"attributes":
    [{"key":"service.name","value":{"stringValue":"hello"}}]},"scopeSpans":[{"spans":
    [{"traceId":"5b8efff798038103d269b633813fc60c","spanId":"eee19b7ec3c1b174",
    "name":"hi","kind":1,"startTimeUnixNano":"1","endTimeUnixNano":"2"}]}]}]}'
  ClickHouse directly (SQL on your telemetry):
    docker exec -it signoz-telemetrystore-clickhouse-0-0 clickhouse-client
    SHOW TABLES FROM signoz_traces;   SHOW TABLES FROM signoz_metrics;
EOF2
}

_devhelp_register "observability" _devhelp_observability
