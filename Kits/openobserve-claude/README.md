# Claude Code → OpenObserve: cost, context and projects on your own Mac

This kit sends Claude Code's own telemetry to OpenObserve running on your Mac,
and gives you a ready dashboard: **AI spend & context**.

- What you spend in USD, per day, per project and per model
- How full each request's context is, per model and per project
- How well the prompt cache works, and when you hit rate limits

Everything stays on your Mac: OpenObserve listens on 127.0.0.1 only, and its
own telemetry and downloads are off. Claude Code sends no prompt or reply
text (those settings stay off; they show as `<REDACTED>`).

**Decide on tool details first.** `OTEL_LOG_TOOL_DETAILS=1` sends tool names
and, for Bash, the full command. Those are kept 2 years, including any secret
ever typed into a command. The dashboard doesn't need them; remove the line
from the settings block if you'd rather not keep them.

**Cost** is Claude Code's own `cost_usd`: what the requests would cost at API
prices. On a subscription or enterprise plan it's an API-equivalent estimate,
not your bill.

Tested with OpenObserve 1.3.0 (open source) and Claude Code 2.1.358 on Apple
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
| `set-token.sh` | Checks the service account's token and saves the login (step 5) |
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
own email and a strong password (keep it in your password manager). This
asks for them, so the password doesn't land in your shell history (zsh):

```sh
read "E?Admin email: "; read -s "P?Password: "; echo
ZO_ROOT_USER_EMAIL="$E" ZO_ROOT_USER_PASSWORD="$P" ~/.local/openobserve/run.sh; unset P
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
Accounts → add** one, e.g. `claude@obs.local`, and copy its **token**. If the
menu doesn't show Service Accounts, open the page directly:
<http://localhost:5080/web/iam/serviceAccounts?org_identifier=default>

Keep the token in your clipboard for step 5; `set-token.sh` asks for it. It
is a password: don't paste it in chats, tickets, git or a command line. (The
open-source edition has no fine-grained roles, so this account can do what
any user can, on this Mac only.)

## 5. Connect Claude Code

1. Copy the hook:
   ```sh
   mkdir -p ~/.claude/hooks
   cp /path/to/kit/hooks/claude-folder-hook.sh ~/.claude/hooks/ && chmod +x ~/.claude/hooks/claude-folder-hook.sh
   ```
2. Merge `claude-settings.example.json` into `~/.claude/settings.json`: add its
   `env` keys to your `env`, and its two `hooks` entries to your `hooks`
   (keep anything already there). Replace `PASTE_DEVICE_NAME` with a short
   name for this Mac, e.g. `sudhakar-mbp`.
3. Save the login: `./set-token.sh`. It asks for the email and the token
   (hidden), checks them against OpenObserve, and only then writes
   `OTEL_EXPORTER_OTLP_HEADERS` (old file kept as `settings.json.bak`).
   The value is `Authorization=Basic <base64>` with a **real space**: Claude
   Code sends `%20` as is, and every export then gets HTTP 401.
4. Restart **every** open Claude Code session (running ones keep the old
   settings), then send one prompt.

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

Check: in the UI, **Logs** → stream `claude`, an **`api_request`** record
within a minute of your prompt. `session_folder` records alone don't prove
it works: they come from the hook, not from Claude Code. Metrics
(`claude_code_cost_usage`) come every 15 s.

No `api_request`? See who OpenObserve refused:

```sh
grep -E '"POST /api/default/v1/(logs|metrics|traces)' ~/.local/state/openobserve/openobserve.log | tail -n 20
```

`401` next to `OTel-OTLP-Exporter-JavaScript` (Claude Code) while `curl`
(the hook) gets `200` means the login in the settings is wrong: run
`./set-token.sh` again, then restart the sessions.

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
A session that moved between folders is filed under the alphabetically first
one (usually the parent).

```sh
./lookup.sh add ~/work/notes "Team notes"
./lookup.sh list
./lookup.sh remove ~/work/notes      # back to "notes"
```

In the UI: **Pipelines → Enrichment Tables → project_lookup →** append a CSV
with the header `folder,project` and your rows. Folders must be full paths
with no trailing slash, as Claude reports them (`/Users/you/work/notes`).

`lookup.sh` reads the login from `OTEL_EXPORTER_OTLP_HEADERS` in
`~/.claude/settings.local.json` or `settings.json`, so there's nothing else
to set. It exits non-zero when the server didn't save the change. Your agent
can run it too: "name the folder ~/work/notes 'Team notes' with lookup.sh".

## If something doesn't work

| What you see | Check |
|---|---|
| No `claude` stream | `curl -s http://127.0.0.1:5080/healthz`; the settings block is in `~/.claude/settings.json` (user settings: Claude ignores these in a repo's `.claude/settings.json`); Claude was restarted |
| Only `session_folder` / `kit_schema` records, no `api_request` | Claude Code's exports are refused: the `grep` in step 5. Usually the login: `./set-token.sh`, then restart every session |
| HTTP 401 in the log | `Authorization=Basic <base64>` with a real space, not `%20`; `./set-token.sh` writes it correctly |
| Metric panels empty, logs fine | `stream-name` must not be in `OTEL_EXPORTER_OTLP_HEADERS` (only the `_LOGS_` and `_TRACES_` ones) |
| Project panels: "stream not found" | `./lookup.sh init`; and send one prompt after installing the hook |
| Projects show "(no repo)" | Sessions from before the hook. New ones get the folder name |

A new token (IAM → Service Accounts → the account → rotate): run
`./set-token.sh` again, then restart every Claude Code session.
