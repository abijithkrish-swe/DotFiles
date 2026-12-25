# Claude Code → OpenObserve: cost, context and projects on your own Mac

This kit sends Claude Code's own telemetry to OpenObserve running on your Mac,
and gives you a ready dashboard: **AI spend & context**.

- What you spend in USD, per day, per project and per model
- How full each request's context is, per model and per project
- How well the prompt cache works, and when you hit rate limits

Everything stays on your Mac: OpenObserve listens on 127.0.0.1 only, and its
own telemetry and downloads are off. Claude Code sends no prompt or reply
text (those settings stay off). It does send tool details: tool names, and
for Bash the command (`OTEL_LOG_TOOL_DETAILS=1`; remove it to stop that).

Tested with OpenObserve 1.3.0 (open source) and Claude Code 2.1 on Apple
Silicon macOS. **For Claude:** if you're helping set this up, read the whole
file first, then do the steps in order. Never print the token or the
Authorization value; check that values are set without showing them.

## What's in the kit

| File | What it is |
|---|---|
| `openobserve/run.sh`, `openobserve/openobserve.env` | Starts OpenObserve with private settings |
| `openobserve/com.openobserve.server.plist` | Starts it at login (launchd) |
| `claude-settings.example.json` | The block to merge into `~/.claude/settings.json` |
| `hooks/claude-folder-hook.sh` | Sends each session's folder, so projects get names |
| `lookup.sh` | Name projects from the terminal (or your agent) |
| `project_lookup.csv` | The same table, to upload in the UI instead |
| `dashboards/ai-spend.json` | The dashboard to import |

## 1. Install OpenObserve

```sh
mkdir -p ~/.local/openobserve/bin ~/.local/state/openobserve && cd ~/.local/openobserve
curl -fLO https://downloads.openobserve.ai/releases/openobserve/v1.3.0/openobserve-v1.3.0-darwin-arm64.tar.gz
curl -fLO https://downloads.openobserve.ai/releases/openobserve/v1.3.0/openobserve-v1.3.0-darwin-arm64.tar.gz.sha256sum
shasum -a 256 -c openobserve-v1.3.0-darwin-arm64.tar.gz.sha256sum   # must say OK
tar -xzf openobserve-v1.3.0-darwin-arm64.tar.gz -C bin && rm openobserve-v1.3.0-darwin-arm64.tar.gz*
cp /path/to/kit/openobserve/run.sh /path/to/kit/openobserve/openobserve.env .
chmod +x run.sh bin/openobserve
```

If the `.sha256sum` file has a different file name inside, compare by hand:
`shasum -a 256 <tar.gz>` against the value in the file. If you downloaded with
a browser instead of curl, also run `xattr -d com.apple.quarantine bin/openobserve`.

## 2. First start: create your admin login

The admin is created on the first start only, from two variables. Pick your
own email and a strong password (keep it in your password manager):

```sh
ZO_ROOT_USER_EMAIL='you@example.com' ZO_ROOT_USER_PASSWORD='choose-a-strong-one' ~/.local/openobserve/run.sh
```

Open <http://localhost:5080>, log in, then stop it with Ctrl-C. The variables
are not needed again.

## 3. Start at login

```sh
sed "s|__HOME__|$HOME|g" /path/to/kit/openobserve/com.openobserve.server.plist > ~/Library/LaunchAgents/com.openobserve.server.plist
launchctl bootstrap gui/$(id -u) ~/Library/LaunchAgents/com.openobserve.server.plist
curl -s http://127.0.0.1:5080/healthz   # {"status":"ok"}
```

Log: `~/.local/state/openobserve/openobserve.log`. Stop: `launchctl bootout
gui/$(id -u)/com.openobserve.server`. Data is kept 2 years
(`ZO_COMPACT_DATA_RETENTION_DAYS=730` in `openobserve.env`).

## 4. A service account for Claude Code

Claude Code should not use your admin password. In the UI: **IAM → Service
Accounts → add** one, e.g. `claude@obs.local`. Copy its **token**.

Make the header value (the email and token joined by `:`, then base64):

```sh
printf '%s' 'claude@obs.local:PASTE_TOKEN' | base64
```

Keep that output for step 5. It is a password: don't paste it in chats,
tickets or git. (The open-source edition has no fine-grained roles, so this
account can do what any user can, on this Mac only.)

## 5. Connect Claude Code

1. Copy the hook:
   ```sh
   mkdir -p ~/.claude/hooks
   cp /path/to/kit/hooks/claude-folder-hook.sh ~/.claude/hooks/ && chmod +x ~/.claude/hooks/claude-folder-hook.sh
   ```
2. Merge `claude-settings.example.json` into `~/.claude/settings.json`: add its
   `env` keys to your `env`, and its two `hooks` entries to your `hooks`
   (keep anything already there). Then replace:
   - `PASTE_BASE64_HERE` with the output of step 4. Keep the `Basic%20` in
     front of it: `%20` is the space.
   - `PASTE_DEVICE_NAME` with a short name for this Mac, e.g. `sudhakar-mbp`.
3. Restart Claude Code (every open session), and send one prompt.

Why each setting:
- Each signal has its own full address (`…/v1/logs`, `/v1/metrics`,
  `/v1/traces`) on OpenObserve's OTLP endpoint.
- `stream-name=claude` goes on logs and traces only: it puts them in the
  `claude` stream the dashboard reads. Metrics must not get it; OpenObserve
  makes one stream per metric (`claude_code_cost_usage`, …).
- `CLAUDE_CODE_ENHANCED_TELEMETRY_BETA=1` turns on traces (each request and
  tool call, with timings).
- Claude Code removes `OTEL_*` variables before it runs hooks, so the hook
  reads the same values from `settings.json` itself.

Check: in the UI, **Logs** → stream `claude` shows records within a minute
(`event_name` `api_request`, `user_prompt`, `session_folder`). Metrics come
every 15 s.

## 6. The project-name table

The dashboard's project panels join a small table, `project_lookup`. It must
exist, even if empty, or those panels show "stream not found":

```sh
cd /path/to/kit && ./lookup.sh init
```

Or in the UI: **Pipelines → Enrichment Tables → add**, name
`project_lookup`, upload `project_lookup.csv`.

## 7. Import the dashboard

UI: **Dashboards → Import** → choose `dashboards/ai-spend.json`. Pick a time
range (e.g. the last 7 days). Days are counted in IST.

Panels that read data you don't have yet show "no data" until it arrives.
"Rate-limit hits" stays empty until you hit one.

## Naming projects

A project's name comes from, in order:
1. the git repository Claude reports (from the folder's git remote),
2. else your row in `project_lookup` for that folder,
3. else the folder's own name (`~/work/notes` → `notes`).

So you add rows only to rename a folder, or to put several folders under one
name. The newest row for a folder wins, so renaming again is just another add.

```sh
./lookup.sh add ~/work/notes "Team notes"
./lookup.sh list
./lookup.sh remove ~/work/notes      # back to "notes"
```

In the UI: **Pipelines → Enrichment Tables → project_lookup →** append a CSV
with the header `folder,project` and your rows. Folders must be full paths
with no trailing slash, as Claude reports them (`/Users/you/work/notes`).

`lookup.sh` reads the login from `OTEL_EXPORTER_OTLP_HEADERS` in
`~/.claude/settings.json`, so there's nothing else to set. Your agent can run
it too: "name the folder ~/work/notes 'Team notes' with lookup.sh".

## If something doesn't work

| What you see | Check |
|---|---|
| No `claude` stream | `curl -s http://127.0.0.1:5080/healthz`; the settings block is in `~/.claude/settings.json` (user settings: Claude ignores these in a repo's `.claude/settings.json`); Claude was restarted |
| HTTP 401 in the log | The header: `Basic%20` + base64 of `email:token`, no spaces or newline |
| Metric panels empty, logs fine | `stream-name` must not be in `OTEL_EXPORTER_OTLP_HEADERS` (only the `_LOGS_` and `_TRACES_` ones) |
| Project panels: "stream not found" | `./lookup.sh init`; and send one prompt after installing the hook |
| Projects show "(no repo)" | Sessions from before the hook. New ones get the folder name |

A new token (IAM → Service Accounts → the account → rotate): make the base64
again and replace it in `settings.json`, then restart Claude Code.
