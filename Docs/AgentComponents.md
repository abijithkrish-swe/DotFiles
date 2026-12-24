# Agent Components — Design & Runbook

How AI coding agents (Claude Code, Codex, Copilot, any MCP client) consume the
tools under `~/Components/` — and only those — without installing or updating
anything on their own.

Read this when you: set up a new machine, add/update a component, or wire up a
new coding agent.

> Status: **steps 1–5 done** for Claude Code: manifest-driven MCP + zsh, sandboxed and Docker `run`, rules + guard hook + permissions. Left: step 6 cleanup; Codex later. See [Implementation order](#implementation-order).

---

## 1. Goals

1. **One approved list.** Agents use only component versions you planned. No
   ad-hoc downloads, no `:latest` images, no "I'll just brew install it".
2. **Agent-agnostic.** Works for any agent that speaks MCP; doesn't depend on
   zsh functions being present in the agent's shell.
3. **Ask before change.** Agents never install, upgrade or remove tools. They
   request; you decide.
4. **Contained execution.** Default: host sandbox. Untrusted code: Docker.
5. **Easy to evolve.** Adding a component version = unpack + one manifest line.

## 2. Architecture

```
                 ~/.config/components/components.conf
                 (approved list — lives in this repo)
                  │               │                 │
           zsh use_* / toolup   MCP server        AGENTS.md rules
           (you, interactive)   (every agent)     (every agent)
                                  │
                   ┌──────────────┴───────────────┐
             mode=sandbox (default)          mode=docker (untrusted)
             your macOS binaries             pinned image @sha256 digest
             sandbox-exec profile            Colima, project mount only
```

Three layers, from weakest to strongest:

| Layer | What | Strength |
|---|---|---|
| Rules | `AGENTS.md` telling agents to use the MCP, never install | Advisory |
| Interface | MCP server exposes only manifest entries; no install tool | Structural |
| Enforcement | Claude Code deny/ask + PreToolUse hook + sandbox, Codex approval/sandbox | Enforced |

Rules alone are not enough — every important rule must also exist as an
enforcement layer where the agent supports one.

## 3. The manifest (`components.conf`)

**Source:** `DotFiles/config/components/components.conf`
**Deployed to:** `~/.config/components/components.conf` (by `install_copy.sh deploy`)

Line-based on purpose: zsh and Node can both parse it with no dependencies
(zsh has no TOML/JSON parser; `jq`/Python aren't guaranteed on a fresh Mac).

Excerpt (see the real file for the full list):

```conf
# ---- tool definitions (rarely change) ----------------------------------
# @tool <name> dir=<folder under ~/Components> [key=value ...]
#   root=   tool home inside the version folder; `|` = candidates (default .)
#   bin=    bin dir relative to root; `|` = candidates (default bin)
#   check=  binary that must exist in bin for a version to be healthy
#   home=   env vars set to the tool home, comma-separated
@tool jdk       dir=JDK       root=Contents/Home|.  check=java      home=JAVA_HOME
@tool maven     dir=Maven     check=mvn             home=M2_HOME,MAVEN_HOME
@tool go        dir=GO        check=go              home=GOROOT
@tool redis     dir=Redis     bin=src|bin           check=redis-server
@tool mysql     dir=Mysql     bin=Core/bin          check=mysql          home=MYSQL_HOME
@tool rust      dir=Rust      check=cargo

# ---- approved versions (change often) -----------------------------------
# <tool> <version> [default] [autoload] [docker=<image>@sha256:<digest>]
jdk       11        default autoload
jdk       17
maven     3.9.12    default
node      20.19.5   default
redis     7.4.5     default autoload
mysql     8.0.43    default autoload
```

The parser rejects the whole file (with line numbers) on: unknown keys/flags,
versions for undefined tools, duplicates, a second `default`, or a `docker=`
image that isn't `@sha256:<64 hex>`.

Two parsers read it: zsh (`70-components-core.zsh`) and toolshelf
(`src/components.ts`). **`zsh -f tests/components/parity.zsh`** runs the
manifests in `tests/components/cases/` plus the real one through both, and
compares accept/reject, tools, versions + flags (sorted), images and every
`# query:` resolution line for line. Run it after changing either parser, and
change both together. Its first run found four differences, all fixed:
- zsh never sorted versions (a quoting slip);
- zsh read `@tool t dir` as `dir=dir`;
- zsh rejected CRLF files;
- toolshelf rejected CRLF files that contain comments.

Rules for the manifest:

- **A version not listed does not exist** to agents, even if its folder is on
  disk. A listed version whose folder is missing is reported as broken.
- `default` = what `toolup`/agents pick when no version is given.
  `autoload` = activated on interactive login (replaces `79-defaults.zsh`).
  `onpath` = only the bin dir goes on PATH at login, e.g. a database client for
  remote hosts. Nothing is activated or started. It is exclusive with `autoload`.
- **Docker images are pinned by digest, never by tag.** Use the multi-arch
  *index* digest (`docker buildx imagetools inspect <image:tag>`) so it
  resolves to arm64 on Apple Silicon.
- Version matching is **exact or unique-prefix only**. `17` → `17`; `2` with
  `20.x` and `22.x` installed → error listing candidates (never a silent pick).
  Versions sort numerically, not lexically.

Who reads it:

| Consumer | How |
|---|---|
| `70-components-core.zsh` | Parses at shell start; `use_<tool>` validates against it |
| `79-defaults.zsh` | Replaced by `autoload` flags |
| `toolup` / `.toolsrc` | Rejects versions not in manifest |
| MCP server | Re-reads on **every** call (no rebuild/restart after edits) |
| Rules file | `components_status` / MCP `list_components` are the source agents quote |

## 4. MCP server — `toolshelf-mcp`

- **Source:** `~/Projects/Personal/toolshelf-mcp` (its own git repo). Never run in place.
- **Installed copy:** `~/Components/toolshelf-mcp`. Built by the repo's `install.sh`,
  the same copy-don't-symlink idea as `install_copy.sh` for the dotfiles.
  `install.sh` stages a copy and builds it with the manifest's default Node.
  It runs the test suite (`npm test`: 71 tests in a fake `$HOME`, including real
  `sandbox-exec` runs) and a smoke test, then swaps it in. Any failure leaves the
  live install alone. `INSTALLED` records the revision.
- **Server name:** `toolshelf`, so agents see its tools as `mcp__toolshelf__*`.
- **Update flow:** edit source → commit → `./install.sh`. Stdio agents pick it
  up on their next start (until then, replies say "reconnect toolshelf"); the
  shared `--http` server restarts at once, after running calls finish (see
  [toolshelf as one local server](#toolshelf-as-one-local-server-2026-12-11)).
  Manifest edits need no reinstall.

### Tools

| Tool | Kind | Purpose |
|---|---|---|
| `list_components` ✅ | read | Manifest entries + on-disk health (ok / broken / on-disk-but-unapproved) |
| `get_component_versions(tool)` ✅ | read | Approved versions for one tool |
| `get_defaults` ✅ | read | `default` / `autoload` versions from the manifest |
| `get_component_env(tools)` ✅ | read | Returns `export JAVA_HOME=…` / `export PATH=…` lines computed from the manifest. Agents prefix their commands with it. No zsh dependency. |
| `resolve_toolsrc(dir)` ✅ | read | A project's `.toolsrc` → exports + the `tools` map for `run`. Shell-only keys (`PATH_PREPEND`, `EXPORT`, MySQL start/stop) are reported, not applied |
| `run(command, cwd, tools?, timeout_seconds?)` ✅ | exec | Runs a command in the macOS sandbox with those versions; `tools` omitted → the project's `.toolsrc`. Applies the blocklist first. Docker mode: step 5 |
| `request_component(tool, version, reason, project?)` ✅ | write-request | Appends to `$XDG_STATE_HOME/toolshelf/requests.jsonl`; you review with `components_requests`. **Never installs.** Says so if the version is already approved |
| `colima_status` | read | One zsh invocation, not five (currently still five) |

Registered in Claude Code (user scope) with the pinned node, via `./install.sh --register`:
`claude mcp add toolshelf -s user -- ~/Components/Node/20.19.5/bin/node ~/Components/toolshelf-mcp/dist/index.js`.
Snippets for VS Code / Codex: `toolshelf-mcp/config/`.

Removed/changed from the first version of the server:

- `activate_component` / `deactivate_component` → replaced by `get_component_env`
  (shell-function commands fail in agent shells — see [Known issues](#8-known-issues--risks)).
- `get_active_versions` → removed; a fresh `zsh -i` only ever shows login defaults.
- Colima start/stop/delete → stay as "returns command for you to run"; not executed.
- No `install`, `upgrade`, `remove`, `download` tool. Ever.

### `run` — sandbox mode (default) ✅

Order of checks, then the run (`toolshelf-mcp/src/sandbox.ts`):

1. **Blocklist:** `~/.config/agents/blocklist.txt` (source:
   `DotFiles/config/agents/blocklist.txt`), `<regex> ## <reason>` per line. A
   match returns the reason and nothing runs, and is logged to
   `$XDG_STATE_HOME/toolshelf/blocked.jsonl` (the guard hook logs there too).
   A missing or invalid list refuses every run (fail closed).
2. **Project dir:** must be a real directory at least two levels under `$HOME`, and
   it or a parent (no higher than two levels below `$HOME`) must contain a project
   marker: `.git`, `.toolsrc`, `package.json`, `pom.xml`, `build.gradle*`,
   `settings.gradle*`, `build.xml`, `Cargo.toml`, `go.mod`, `pyproject.toml`,
   `Makefile`, or an empty `.toolshelf`. A folder of projects such as
   `~/Projects/Personal` is therefore rejected. It is never inside `~/.config`,
   `~/.local`, `~/.cache`, `~/Library`, `~/Components`, `~/.ssh`, and similar.
3. **Versions:** approved only, with the same matching rules as everywhere else.
4. **Environment:** built from scratch, nothing inherited (no tokens, no `use_secret` values):
   - PATH = approved component bins + `/usr/bin:/bin:/usr/sbin:/sbin` (no Homebrew);
   - the tools' home variables (`JAVA_HOME`, `GOROOT`, …);
   - proxy variables;
   - cache variables pointing at the sandbox caches;
   - `GOTOOLCHAIN=local`;
   - `MAVEN_OPTS` / `GRADLE_OPTS` with `-Djava.io.tmpdir`, because macOS Java ignores `TMPDIR`.
5. **Sandbox-only caches** under `$XDG_CACHE_HOME/toolshelf/`:
   - **Maven:** a generated `settings.xml` with proxy and local repo, passed via `MAVEN_ARGS`.
   - **Gradle:** a generated `gradle.properties` with proxy, `daemon=false` (a daemon
     would outlive the run's sandbox), and toolchains limited to approved JDKs.
   - **npm, Cargo, Go:** caches set through environment variables.

   The generated files are rewritten before every run, so a run can't change them
   for the next one. Your own caches are never writable.
6. **Sandbox profile** (`sandbox-exec`, generated per run into `$XDG_STATE_HOME/toolshelf/runs/<id>.sb`):
   - **write:** project dir, sandbox caches (including a private per-run tmp), `/dev/null` and similar;
   - **read:** everything except credentials and private data: `~/.ssh`, `~/.gnupg`,
     `~/.aws`, `~/.kube`, `~/.docker`, `~/.config/{secrets,gh,docker,npm,gcloud,claude-personal}`,
     `~/.claude*`, `~/.codex` (Codex / ChatGPT app login tokens), `~/.netrc`, `~/.npmrc`, Maven/Gradle/Cargo credential files,
     (writes also allow one folder in `/tmp`: `pnpm-store-operation-locks-<uid>`, where pnpm ≥ 12
     keeps `.lock` files no matter what `TMPDIR` says; `/tmp` itself stays unwritable)
     shell history (`~/.zshcache`), and all of `~/Library` (keychains, app data, cookies);
   - **network:** localhost only. That covers the zero-trust proxy and local test servers.
     There is no DNS, no direct internet, and no unix sockets, so the Docker socket is unreachable too.
7. **Run:** `zsh -f -c <command>` in its own process group. The timeout (default
   600 s, max 3600) kills the whole tree. The response has the exit code, duration
   and the last 8 KB of output (`tail_kb` changes it, up to 64). The full log is at
   `$XDG_STATE_HOME/toolshelf/runs/<id>.log`.

Verified on this Mac:
- **Blocked:** `brew install` and `curl … | bash`;
- **Refused:** writes outside the project, and reads of `~/.ssh`, shell history and `~/Library`;
- **Direct internet fails;**
- **Real dependency builds through the proxy:** Maven 3.9 and 4 with JDK 17 and 25,
  Gradle 8.14 and 9.3, `npm install`, `cargo run` with a crate, and `go mod tidy && go run`.

**Known limit:** Node's built-in `fetch()` ignores proxy variables, so it can't
reach the internet from a run (npm itself works).

### `run` — docker mode (untrusted code) ✅

Use `run(command, cwd, tools: {<one tool>}, mode: "docker", network?: "none" | "proxy")`
(`toolshelf-mcp/src/docker.ts`).

- **Image:** the one requested tool's `docker=` entry from the manifest. It must be
  pinned by digest, otherwise the run is refused. Exactly one tool per run, because a
  run uses one image. Build-tool images include their JDK: Maven 3.9.12 and
  Gradle 8.14.4 use 17, Gradle 9.3.1 uses 25. JDK 26.0.2 and Maven 4 have no
  image, and the error says which versions do. Images are pulled on first use
  (the pinned digest only), quietly.
- **Mounts:** the project at `/work`, read-write; files written there are owned by you.
  Nothing else from the Mac is visible: no `/Users`, no Docker socket, no SSH agent.
- **Container limits:** your uid, `--cap-drop ALL`, `no-new-privileges`, 2 CPUs,
  4 GB memory, 1024 processes. `/tmp` is a fresh 2 GB tmpfs that serves as `HOME`.
  Tool homes point there too (`GRADLE_USER_HOME`, `CARGO_HOME`, `GOPATH`,
  `-Duser.home`), because images keep them in root-owned folders.
- **No caches across runs.** Each run starts empty, so nothing planted by one
  untrusted run survives to the next. Dependencies download again each time.
- **`network: "none"`** is the default: no network at all.
- **`network: "proxy"`** gives enforced proxy-only access. Each run gets its own
  `--internal` Docker network, which has no route out. Its only exit is a forwarder
  container (`@image proxy-forwarder`, `alpine/socat`, pinned) on both that network
  and the bridge, which passes port 3128 to the Mac's proxy at `host.lima.internal`.
  - Proxy settings are passed in for curl, npm, cargo and go; for Java through
    `MAVEN_OPTS`/`GRADLE_OPTS`; and for Maven through a generated `settings.xml`
    mounted at `/opt/toolshelf/`.
  - Verified: npm, Maven, cargo and go builds fetch their dependencies. Direct
    internet fails (no DNS), and a raw connection to the Mac's proxy port fails
    (`ENETUNREACH`).
- **Timeout:** `docker kill` on top of killing the process group. Containers,
  the network and the forwarder are always removed afterwards.
- **No blocklist in docker mode.** Commands can't affect the host's tools,
  so the blocklist, which protects them, applies to sandbox mode only.
- **Colima must already be running.** If it isn't, the error says to run `costart`;
  toolshelf never starts it.

### toolshelf as one local server (2026-12-11)

**Why.** By default every app (Claude Code ×2, Codex, Cursor, the Claude app)
starts its own stdio toolshelf and keeps it until reconnected. After
`./install.sh` the old processes go on with the old code, so a fixed bug "comes
back" (Cursor's Xcode build ran on a process from before the fix). Stdio
processes now end each reply with a "reconnect toolshelf" note once their
install is replaced (`src/stale.ts`). The real fix is one shared server that
launchd keeps running and `install.sh` restarts. It's opt-in: plain
`./install.sh` still installs stdio only.

**Design.**
- `node dist/index.js --http` (`src/http.ts`): stateless Streamable HTTP on
  `127.0.0.1:7341/mcp`, with a fresh MCP server per request. There is no session
  to lose, so a restart is invisible to the apps.
- Two launchd agents that take turns, `com.toolshelf.mcp.a` and `.b`
  (`~/Library/LaunchAgents/`), made from `launchd/com.toolshelf.mcp.plist.in`
  by `src/launchd.ts`:
  - `RunAtLoad`; `KeepAlive` restarts only after a failed exit
    (`SuccessfulExit false`).
  - `ProcessType Interactive`, so builds aren't throttled.
  - Log: `~/.local/state/toolshelf/http.log`.
  - `ExitTimeOut` = the drain time + 60 s.
- **The environment is toolshelf's own, fixed at install time**, never the
  calling app's: `HOME`, a fixed `PATH`, non-default `COMPONENTS`/manifest/XDG
  paths, the proxy (`TOOLSHELF_PROXY`, `https_proxy`/`http_proxy`/`no_proxy`)
  and `TOOLSHELF_OTLP_ENDPOINT`. Change the proxy → `./install.sh --http-restart`.
- **Install = handover** (`install.sh`, since 23 Dec 2026). Before, a restart
  drained running calls first, and every app got "restarting, retry" for up to
  15 minutes (9 minutes on 23 Dec, behind long e2e runs). Now:
  1. It starts the idle agent on the new code: bootout (it's stopped, so
     instant, and launchd drops the old definition) + bootstrap. The new server
     finds the port taken and retries every 50 ms.
  2. `launchctl kill TERM` to the serving agent. That server closes its
     listening socket at once (the new one binds within ~50 ms) and finishes
     its running calls on their open connections, up to
     `TOOLSHELF_HTTP_DRAIN_SEC` (900).
  3. When done, it exits 0 if another server holds the port (launchd leaves it
     stopped), else 1 (launchd starts it again, so a stray SIGTERM never leaves
     no server).
  4. `install.sh` waits for a new pid on `/health` (about a second).

  If the idle agent is still finishing an earlier install's calls, `install.sh`
  waits for it first. At login both agents start: the second finds a toolshelf
  server on the port for `TOOLSHELF_HTTP_TAKEOVER_SEC` (30), exits 0 and stays
  stopped. The first install moves off the old single agent
  `com.toolshelf.mcp` (bootout in the background: its calls finish there; its
  plist is removed). Plain `./install.sh` hands over too when an agent is
  loaded. Tests: `test/handover.test.mjs` (two real servers),
  `test/install-http.test.mjs` (a fake launchctl).
- **Who's calling:** the `X-Toolshelf-Client` and `X-Toolshelf-Config` headers
  label telemetry per request (`agent.client`, `agent.config`,
  `toolshelf.transport=http`).

**Security model.**
- It listens on 127.0.0.1 only. The `Host` header must name it (421 otherwise),
  which blocks DNS rebinding. Any `Origin` header gets 403, so a web page can't
  drive it.
- Every `/mcp` request needs a bearer token: `~/.config/toolshelf/token`, 0600,
  made on first start. `GET /health` needs no token and returns only
  `{status, active, pid}`.
- Sandboxed `run`s can reach localhost (proxy, adb) but can't read
  `~/.config/toolshelf` (`SECRET_PATHS`), so a build can't call toolshelf.
- **No app config holds the token:**
  - Claude Code: HTTP with `headersHelper` = `<install>/bin/toolshelf-headers
    claude-code <config>`, which reads the file on every connect.
  - Codex, the Claude app and Cursor: `index.js --bridge --client NAME`, a thin
    stdio → HTTP forwarder (`src/bridge.ts`) that reads the token file itself.
    - Codex: the ChatGPT app's Codex shares `~/.codex/config.toml` with the CLI
      but not the shell's env, so `bearer_token_env_var` gets 401 there.
    - Cursor: direct HTTP would need the token in `mcp.json`.
    - The Claude app only starts stdio servers.
  - The bridge has no state and rarely changes, so it can stay up across server
    restarts. It replaces `npx mcp-remote`, which rule 2 forbids.

**Switch-over** (the user runs these; agents don't, all blocklisted):
1. `./install.sh --http`, then `curl -s 127.0.0.1:7341/health`.
2. `./install.sh --print-config --http` lists the apps and which already use
   the shared server; `./install.sh --print-config --http <app>…` (apps:
   `claude-code codex claude-app cursor antigravity`, or `all`) prints, with
   this machine's paths:
   - the `claude mcp add-json …` lines for both Claude Code configs (or use
     `./install.sh --http --register`);
   - the `codex mcp add … --bridge` line plus the approval and
     `tool_timeout_sec` lines to add again;
   - the bridge JSON for the Claude app, Cursor and Antigravity (the app reads
     `~/.gemini/config/mcp_config.json`; it has no MCP screen, so ask its
     agent to call `list_components` to check). Antigravity has no guard
     hook: its own terminal commands aren't checked, as with Cursor's Shell.
3. Restart or reconnect each app (`/mcp` in Claude Code).

**Rollback:** `./install.sh --http-uninstall` (bootout, removes the plist,
keeps the token), then `./install.sh --register` (stdio in Claude Code) and
restore the stdio entries from `./install.sh --print-config` in Codex, Cursor
and the Claude app.

**Token rotation:**
1. Delete `~/.config/toolshelf/token`.
2. `./install.sh --http-restart`: the server makes a new token on start.
3. Nothing else: the headers helper and the bridge read the file on every
   connect or request. Only a hand-made direct-HTTP entry with the token pasted
   in needs editing.

**Not verified yet:**
- macOS permission (TCC) prompts for a launchd process doing Simulator,
  keychain (`IOS=device`) or Desktop/Documents work.
- Whether Cursor expands `${env:VAR}` in `headers` (moot with the bridge).

## 5. Agent guardrails

All sources are in `DotFiles/config/agents/`, deployed to `~/.config/agents/`.
`install_copy.sh agents` (which `deploy` offers) merges them into every Claude
Code config on the machine.

### Rules file (all agents) ✅

**Source:** `DotFiles/config/agents/AGENTS.md`. It is the single source of the
rules, seven short ones, because long rule files get ignored:
1. tools only via toolshelf;
2. never install or upgrade, and use `request_component` instead;
3. builds and tests via `run`, docker mode for untrusted code;
4. `run` isn't for edits, temp files in `$TMPDIR`;
5. never change build-tool or toolchain versions;
6. ask before adding dependencies;
7. never read secrets.

**Style:** the writing rules of ASD-STE100 (Simplified Technical English), not
its dictionary:
- one instruction per sentence, in the imperative, with conditions first
  ("If a version is missing, call `request_component`. Then tell the user.");
- one name for each thing;
- at most 25 words a sentence; lists are exempt.

Why: models follow short, unambiguous imperatives most reliably.

**Size limit:** 1600 bytes, because the whole file is sent in every session.
Explanations (why quiet flags, how to batch steps) live in `devhelp toolshelf`
instead. `perl tests/agents/agents-md-test.pl` checks the size, that the
seven rules are present, and sentence length.

| Agent | How it gets the rules | Status |
|---|---|---|
| Claude Code (default, `~/.claude`) | `~/.claude/CLAUDE.md` imports `@~/.config/agents/AGENTS.md` | ✅ |
| Claude Code (personal, `myclaude` → `~/.config/claude-personal`) | `CLAUDE.md` in that dir, same import | ✅ |
| Codex (CLI, and the Codex part of the ChatGPT app; both use `~/.codex`) | `~/.codex/AGENTS.md` | next |
| Claude app (Chat / Cowork) | toolshelf's server instructions (below) | ✅ |
| Copilot / others | their global instructions file | not planned for now |

**Every MCP client also gets the rules from toolshelf itself.** At startup
toolshelf reads `~/.config/agents/AGENTS.md` (`$TOOLSHELF_AGENTS_MD` overrides)
and sends it unchanged as MCP server instructions, about 360 tokens. So an app
that never reads `AGENTS.md`, like the Claude app, still has the same rules,
from the same file. If the file is missing, toolshelf sends a one-line
fallback: don't install, use `run`, and tell the user that the rules file is
missing. Claude Code gets the rules twice, through the import and through
toolshelf. That costs about 360 tokens a session, and in return the rules
still apply when toolshelf is down.

### Claude Code ✅

`myclaude` sets `CLAUDE_CONFIG_DIR=~/.config/claude-personal`. Claude Code then
reads settings, hooks, permissions, `CLAUDE.md` **and MCP registrations** from
that dir instead of `~/.claude`. Everything below is therefore applied to both
configs:
- `install_copy.sh agents` covers settings, hooks, permissions and `CLAUDE.md`.
- toolshelf's `install.sh --register` covers the MCP registration.

`DotFiles/config/agents/claude-settings.json` is merged into each `settings.json`:
- permission lists are unioned;
- our hook replaces an older copy of itself;
- everything else in the file is kept, in order;
- the file is backed up to `Backup/<ts>/home/` first, and re-running is a no-op.

| Setting | Value |
|---|---|
| `permissions.allow` | read-only toolshelf tools (`list_components`, `get_component_versions`, `get_defaults`, `get_component_env`, `resolve_toolsrc`, `colima_status`) and `request_component`, which only records a request. Also read-only Bash commands that came up often in a transcript scan (`/fewer-permission-prompts`, 2026-11-11) and that Claude Code doesn't already allow: `docker image inspect/ls`, `docker history`, `docker system df`, `docker compose logs/ps`, `colima status/list`, `git merge-base`, `claude mcp get`, `shasum`, `defaults read`, `sips -g`. Never interpreters, `awk`, task runners or anything that writes |
| approval for `mcp__toolshelf__run` | the guard hook asks (bouncer mode) or allows (guide mode). Not a `permissions.ask` rule: Claude Code lets an ask rule win over a hook's allow (2.1.341), so guide mode still prompted. `install_copy.sh agents` removes the old rule (`retired`) |
| blocklist: installers and config CLIs | Agents can't run `install_copy.sh deploy/sync/agents/identity/backup restore`, toolshelf's `install.sh --register`, `claude mcp add/remove`, `claude config set/add/remove` or `codex mcp add/remove`. These write agent configs from inside a script, so the path-based write rules can't see them. Without this rule, an agent could edit the repo's `claude-settings.json` and apply it itself. Read-only verbs stay allowed. Agents edit the repo and print the command; you run it and see every change it reports. |
| `permissions.deny` | a backstop to the hook for the most common install commands: sudo, Homebrew changes, global npm, pip, rustup, cargo install, sdkman, nvm, softwareupdate. Also `Edit(...)` (every file-editing tool) on the rules themselves: `~/.config/agents/**`, `~/.config/components/**` and both configs' `settings.json`/`settings.local.json`, so an agent can't loosen its guardrails or approve its own version requests.
The same goes for the other agent apps' rules and MCP configs:
- `~/.codex/AGENTS.md`, `~/.codex/config.toml` and `~/.codex/rules/**`;
- the Claude app's `claude_desktop_config.json`;
- `~/.cursor/mcp.json`.

`Read(~/.codex/auth.json)` is denied too (the Codex / ChatGPT login tokens). Bash writes to the same paths are caught by a blocklist rule; reads stay allowed. You change these in the dotfiles repo and deploy |
| `hooks.PreToolUse` (matcher `Bash`) | `$HOME/.config/agents/guard.sh` |
| `env` | OpenTelemetry export to the local SigNoz, labelled `agent.config=claude` / `myclaude` per config (the merge fills in `{agent_config}`); the user's own env keys are kept. Every setting and why: `Docs/Observability.md` |
| `hooks.Notification` / `hooks.Stop` | `afplay` Sosumi (needs input or approval) / Glass (reply done). Every config gets them, `myclaude` included |

**`guard.sh`** is a Perl script with no dependencies. It reads the hook JSON, matches
`tool_input.command` against `blocklist.txt` (the same list `run` uses), and exits 2
with the reason. Claude sees the reason and is pointed at `request_component`.
- **Logging:** each block appends one JSON line (time, source, reason, match,
  command, cwd, session) to `~/.local/state/toolshelf/blocked.jsonl`, shared with
  `run`. Best effort: a logging failure never changes the decision. Review with
  `toolshelf_report`.
- **Heredocs:** heredoc bodies are file content, so they are not matched. Writing docs
  that mention blocked commands is fine. A heredoc fed to a shell or interpreter
  (`bash <<EOF`, `cat <<EOF | sh`) is matched as code.
- **Fails closed:** a missing blocklist blocks every Bash command.
- **Verified:** 28 cases in total.
  - Blocked: install, upgrade and fetch-and-run patterns, including ones after `cd x &&`,
    in an executed heredoc, or after a data heredoc.
  - Passed: normal builds, `.venv/bin/pip`, `grep "sudo"`, `GOTOOLCHAIN=local`, and doc heredocs.
- **Residual false positives:** blocked words inside quoted arguments, for example a
  commit message that mentions one. Rephrase, or write the text to a file first.

Not used: Claude Code's built-in `/sandbox`. Builds go through toolshelf `run`,
which has its own sandbox. Revisit if Claude's direct Bash calls need confining too.

#### Host rules (2026-11-28)

`blocklist.txt` stops installs. It didn't stop agents using toolchains in their own
shell, outside toolshelf. A check of SigNoz on 2026-11-28 covered every Bash command
since 2026-11-13: 7,412 from Claude Code and 12 from Codex. About 1,700 of the Claude
commands used a toolchain directly. Codex sent everything through toolshelf.

| What agents did | Count | Why it's a problem |
|---|---|---|
| `python3 - <<EOF … s.replace(…) … write_text` to edit files | ~830 | The edit skips the Edit tool: you see no diff, and the `Edit(...)` deny rules don't apply. It uses macOS's `/usr/bin/python3`, which isn't an approved component |
| `python3 helper.py`, JSON parsing with `python3` | ~400 | An unapproved interpreter, outside the sandbox |
| `perl -0pi -e …`, `sed -i …` | ~430 | The same edit problem as python |
| `PATH=~/Components/Node/26.7.0/bin:… node vite.js`, `npm`, `pnpm` | ~60 | It skips toolshelf's version choice and sandbox. It was done to keep a dev server running, which `run` can't do because of its timeout |
| `docker run/build/compose/exec` on lorebase's own images and SigNoz | ~350 | toolshelf's Docker mode runs only manifest-pinned images, so these have no toolshelf route |

**Why it happened:** almost every one was approved by auto mode
(`decision_source=config`), so the user was never asked. Agents treat `python3` and
`perl` as basic shell utilities because macOS ships them.

**The fix:** `host-rules.txt` holds rules for the agent's own shell. Only `guard.sh`
reads it. toolshelf `run` doesn't, because inside `run` these tools are the approved
ones. The rules:
- **Block `python`/`python3`**, except a project venv's `.venv/bin/python`. Edit files
  with the Edit tool, and run scripts with `run` and `tools: {"python": ""}`.
- **Block in-place `sed -i` and `perl -i`.** Read-only `sed` and `perl` still work.
- **Block `node`/`npm`/`npx`/`pnpm`/`yarn`/`tsc`/`vite`/`vitest`, and `java`/`mvn`/`gradle`/`go`/`cargo`.**
  Use `run` for these. A dev server is the user's to start: the agent tells them the command.
- **Ask before Docker commands that change things** (run, build, exec, rm, rmi, prune,
  compose up/down …). The hook answers `permissionDecision: "ask"`, and Claude Code
  then asks the user, even in auto mode. Read-only Docker commands still pass.

**How matching works:** the rules match only at the start of a command (`{CMD}` in
the file), after any `VAR=…`, `env` or `time` words. Heredoc bodies are skipped, and
quoted strings are blanked first. So `which node`, `git commit -m "use python3"` and
docs written with heredocs all pass. `bash -c "python3 …"` also passes. That's
accepted: these rules are a speed bump with a clear message, not a wall.

**Checked:**
- `tests/agents/host-cases.txt`: 58 cases.
- A replay of the 7,558 recorded Claude commands through the new guard: about 1,090
  blocked by the python rule, about 430 by the edit rule, 63 by the Node rule, and about
  350 asked (docker). The commands that still passed but mention these tools were all
  heredoc doc text or quoted script text.
- The shared cases (`guard-cases.txt`) run with the host rules off, because they also
  describe what toolshelf `run` allows (`npm install`, `cargo build` …).

**A machine where the agent has full access** (for example a personal Mac): set
`AGENT_HOST_RULES=off`. Put it in that machine's `~/.zshrc.local`, or in the `env`
of its Claude settings (`install_copy.sh agents` keeps keys it doesn't own). The
host rules then don't apply. `blocklist.txt` still applies: no installs, no writes to
the guardrails, and colima and the config CLIs stay the user's. That keeps
components on the manifest and config flows even when everything else is open.

### Claude app (Chat / Cowork) ✅

- **Config:** `~/Library/Application Support/Claude/claude_desktop_config.json`, `mcpServers`.
- **Registration:** by hand. Paste the JSON from `toolshelf-mcp/install.sh
  --print-config` into `mcpServers`, then restart the app.
- **Rules:** toolshelf's server instructions, which are `AGENTS.md` itself.
- **Not here:** no hook and no Claude Code permissions. Chat and Cowork have
  no shell of their own, so toolshelf `run` is their only way to execute
  anything, and its sandbox and blocklist apply.
- **Approvals:** the app asks before each tool use. Don't "always allow" `run`.

The app's Code tab is Claude Code and uses `~/.claude`.

### Codex (CLI, and the Codex part of the ChatGPT app): registration by hand, rules next

- **Config:** both read `~/.codex/config.toml`. The ChatGPT app keeps its
  own entries there too (`node_repl`, `computer-use`, plugins, `[desktop]`).
- **Registration:** Codex's own command, printed by
  `toolshelf-mcp/install.sh --print-config` with this machine's paths:
  ```
  codex mcp remove toolshelf; codex mcp add toolshelf --env COMPONENTS=… --env COMPONENTS_MANIFEST=… -- <node> <server>
  ```
  The `codex` CLI comes bundled in the ChatGPT app
  (`/Applications/ChatGPT.app/Contents/Resources/codex-cli/bin/codex`); it
  isn't on PATH. `codex mcp add` keeps the rest of `config.toml`, comments
  included (checked on a throwaway `CODEX_HOME`).
- **Old entries:** `codex mcp list`, then `codex mcp remove <name>`. Here
  that's `dev-env`, the retired `MyComponentsMCP`.

### Cursor: registration by hand

`~/.cursor/mcp.json`, `mcpServers`: paste the same JSON as for the Claude app
(`install.sh --print-config`). Cursor doesn't read `AGENTS.md` globally; it
gets the rules from toolshelf's server instructions.

**Why by hand:** registering happens rarely: a new machine, a new default
Node, a moved install. Each app's format is its own, and changes with app
updates. Printed instructions cost no code, and you see every change.
`install.sh` prints them on the first install and when the node path changes.

- **Rules ✅:** `install_copy.sh agents` copies `AGENTS.md` to
  `~/.codex/AGENTS.md`, because Codex has no import. Every deploy keeps it
  current. Codex also gets the same text from toolshelf's server instructions.
- Codex has its own shell, so its `approval_policy` / `sandbox_mode` matter.
  Keep approvals on.
- toolshelf's sandbox hides `~/.codex`, which holds the app's login tokens.

**Planned: Codex command rules** (`~/.codex/rules/*.rules`, execpolicy). What
we know, tested with the bundled `codex execpolicy check --rules F -- <cmd>`
(the `--` is required):
- **Syntax:** `prefix_rule(pattern=[…], decision=…)`. The decision is
  `allow`, `prompt` or `forbidden`; anything else is a parse error. A list
  inside the pattern means any of those (`["brew", ["install", "upgrade"]]`).
- **Matching:** an exact prefix of the command's words. `brew list` doesn't
  match a `brew install` rule.
- **Gaps:** a full path to the program (`~/.cargo/bin/cargo install`) or a
  shell wrapper (`zsh -lc "… && cargo install …"`) doesn't match. Codex often
  runs commands as `/bin/zsh -lc "…"`. Whether it looks inside that wrapper
  at runtime is untested.

The plan: a separate `toolshelf.rules` of `forbidden` rules for the plain
forms (brew install/upgrade, sudo, global npm, bare pip install, cargo
install, rustup), deployed by `agents`, with a test that runs
`execpolicy check` on blocked and allowed commands. Documented as a partial
speed bump, not a wall. `default.rules` is Codex's own file ("always allow"
answers land there): leave it alone. Its one stale Flutter rule was removed
on 2026-11-12, with a backup in `Backup/`.

### Copilot / others

Usually rules-only plus whatever approval setting the client offers for
terminal commands (keep auto-approve **off**). Treat them as the least trusted
agents.

## 6. Repo layout

```
DotFiles/config/components/components.conf     # the manifest
DotFiles/config/agents/AGENTS.md               # shared rules
DotFiles/config/agents/blocklist.txt           # shared by guard.sh + MCP run
DotFiles/config/agents/host-rules.txt          # guard.sh only: python/node/sed -i in the agent's shell (§5 Host rules)
DotFiles/config/agents/guard.sh                # Claude Code PreToolUse hook
DotFiles/config/agents/claude-settings.json    # merged into each Claude config's settings.json
```

`deploy` copies these to `~/.config/agents/`; `install_copy.sh agents` merges
into Claude configs. The sandbox profile is generated per run by toolshelf-mcp
(no template file). MCP server source stays in its own repo.

## 7. Runbooks

### New machine

The complete ordered checklist is in **`INSTALL.md` → "New device: full
setup"**: base tools, dotfiles, identity, proxy, GitHub token, Colima,
components, toolshelf, other apps, SigNoz, verify. The agent-specific points:

- **Order:** install `~/Components/` before toolshelf, with **one Node first**,
  because toolshelf builds and runs with the manifest's default Node.
- **toolshelf:** `sh install.sh --register` builds, tests and installs it
  into `<components>/toolshelf-mcp`, and registers both Claude Code configs.
  For another layout, use `--prefix` / `--components` / `--manifest`, and see
  `sh install.sh --help`.
- **Other apps** (Codex / ChatGPT, Claude app, Cursor): paste what
  `sh install.sh --print-config` prints. It always uses the **absolute path
  to the pinned node**, because each app's PATH differs.
- **Rules:** `sh install_copy.sh agents` merges the guardrails into Claude
  Code and copies `AGENTS.md` to `~/.codex/`. The other apps get the rules
  from toolshelf's server instructions.
- **Docker images:** pinned ones are pulled on first use. `components_images`
  shows which are present.
- **Verify:** ask an agent "list my components", then "run `java -version`
  with JDK 17".

### Add a new version of an existing component

1. Unpack to `~/Components/<Dir>/<version>/`.
2. Add a line to `DotFiles/config/components/components.conf`
   (+ `docker=` digest if it has a Linux image counterpart).
3. `./install_copy.sh deploy` (or `sync`).
4. `components_check`. No MCP rebuild needed.

### Install Rust (tool already defined, no versions yet)

1. Download the standalone installer tarball for `aarch64-apple-darwin`.
2. `./install.sh --prefix=$HOME/Components/Rust/<ver>` — **not rustup**
   (rustup self-updates toolchains, which bypasses the approved list).
3. Add `rust <ver> default` to the manifest, deploy, check `list_components`.
4. `CARGO_HOME` (registry cache, `cargo install` bins) is `$XDG_DATA_HOME/cargo`;
   it is a cache, not the toolchain.

### Add a brand-new component type

1. Unpack to `~/Components/<Dir>/<version>/`.
2. Add `@tool` line + version lines to the manifest.
3. Only if it needs special behaviour (start/stop like Redis/MySQL): add a zsh
   module `7x-<tool>.zsh`. Plain PATH/HOME tools need no code.
4. Deploy, `components_check`.

### Update / retire a version

1. Add the new version first; switch `default`/`autoload` to it.
2. Grep projects for `.toolsrc` pinning the old one.
3. Remove the manifest line, then the folder. Agents stop seeing it immediately.

### Refresh Docker digests (security updates)

1. `docker buildx imagetools inspect <image:tag>` → copy index digest.
2. Update the manifest line, review the diff, commit.
3. Do this deliberately (e.g. monthly). Pinned digests don't self-update.

### Run a project (sandbox or docker mode)

You ask the agent in plain words. It calls toolshelf `run` with the right
arguments. Cheat sheet: `devhelp toolshelf`.

1. **Pick the mode.**
   - **Sandbox** (default) is for your own projects. It uses your approved
     installs and keeps caches between runs.
   - **Docker** is for untrusted code: freshly cloned repos, scripts from the
     internet, unreviewed generated code, dependencies with install scripts.
     It uses one tool per run, with that tool's pinned image.
2. **Make sure the project qualifies.**
   - The folder (or a parent) has `.git`, `.toolsrc`, `package.json`, `pom.xml`,
     `build.gradle*`, `Cargo.toml`, `go.mod`, `pyproject.toml`, `Makefile`, or an
     empty `.toolshelf`.
   - The versions it needs are approved (`components_check`). For docker mode
     they also need a `docker=` image (`components_images`).
3. **Pin versions per project (optional).** Put them in `.toolsrc`, for example
   `JDK=17` and `MAVEN=3.9`. `run` uses it when no tools are given, and
   `toolup` uses it in your shell.
4. **Ask**, for example:
   - "Build and test ~/Projects/Personal/app with JDK 17 and Maven"
   - "This repo is untrusted; run its tests in docker, with network for dependencies"

   Docker mode also needs Colima running (`costart`).
5. **Check results:**
   - The reply has the exit code and the last 8 KB of output.
   - The full log is in `~/.local/state/toolshelf/runs/<id>.log`.
   - Requests for missing versions show up in `components_requests`.
6. **Review now and then:** `toolshelf_report [days]` summarises runs (by
   project, exit code, the most common commands, slowest, failed, ones that hit
   the sandbox or edited files) and every blocked attempt with its reason. Use
   it to tune `blocklist.txt` and Claude's `permissions.allow`.

Typical arguments:

```
run cwd: ~/Projects/Personal/app  tools: {"jdk": "17", "maven": ""}  command: mvn -q test
run cwd: ~/Projects/x  tools: {"python": ""}
    command: python3 -m venv .venv && .venv/bin/pip install -q -r requirements.txt && .venv/bin/pytest -q
run cwd: ~/Projects/untrusted  tools: {"node": "22"}  mode: docker  network: proxy
    command: npm ci --silent && npm test
```

### Mobile builds in the sandbox (2026-12-07)

An agent in Media Vault ran `flutter run -d <iPhone>` through `run`. It failed
on Xcode's caches in `~/Library`, then on result bundles in the per-user temp
folder; signing and the device connection would have come next. The sandbox
blocks all of `~/Library` (keychains, app data). The user chose to open what
mobile builds need, including signing:

| Where | What sandboxed runs may use | Why |
|---|---|---|
| Every run | write `~/.android` | Gradle's debug keystore and adb state; debug builds use the user's own debug key. Devices are reached through the user's adb server (`adb start-server`) on localhost:5037, which is already allowed |
| Flutter runs | write `.gradle`, `build`, `.kotlin` in the SDK's `packages/flutter_tools/gradle` | Android apps `includeBuild()` Flutter's Gradle plugin and Gradle builds it in place; blocked, Gradle 9.5 only reported "The settings are not yet available for build" |
| `.toolsrc` `IOS=build` | `~/.swiftpm` (SwiftPM's own folder; without it package resolution failed with `permissionDenied`), Xcode DerivedData, SwiftPM caches, CoreSimulator, Xcode's SDK index files and prefs, the per-user cache folder, and only `ResultBundle_*.xcresult` in the per-user temp folder | `xcodebuild`, Swift packages, result bundles, the Simulator. The temp folder holds other apps' temp files: the first version opened all of it, and the real-sandbox test caught that |
| `.toolsrc` `IOS=device` | everything in `build`, plus read the login keychain, provisioning profiles and security prefs, write iOS DeviceSupport, connect to the usbmuxd socket | signing as the user and installing on connected iPhones |

Also, from the macOS sandbox log of a failed iPhone run (2026-12-08):
- **Every run:** the folders on the way to an opened path (`~/Library`,
  `~/Library/Android`, `~/Library/Developer` …) can be looked up but not
  listed. realpath() and Foundation check each parent, and javac failed on
  `~/Library` itself. Also allowed for every run: the JVM's
  `T/hsperfdata_<user>` perf files.
- **`IOS=build`:** writes anywhere in the per-user temp folder
  (`/var/folders/…/T`), and `~/Library/Developer/DVTDownloads` read-only
  (Xcode's Metal toolchain). Xcode's tools ignore `$TMPDIR` and write to that
  folder under their own names:
  - Foundation's safe-save folders (`TemporaryItems/NSIRD_*`);
  - `swbuild.tmp.*`;
  - actool's UUID files and `Untitled-*.uicatalog` databases;
  - `ibtoold-<pid>/`.

  Opening these one name at a time broke six times in a row (2026-12-08 to
  12-11), so `IOS=` projects get the whole folder for writing, through a
  write-only rule. Reading it was never blocked, and other runs still can't
  write it.
- **Swift macros (`IOS=` runs):** SwiftUI's `@State` and other macros run in a
  plugin sandbox of their own, which can't start inside toolshelf's
  ("swift-plugin-server produced malformed response"). toolshelf sets
  `XCODE_XCCONFIG_FILE` to a generated xcconfig with
  `OTHER_SWIFT_FLAGS = $(inherited) -disable-sandbox`, so every `xcodebuild` in
  the run passes it, Flutter's included. The plugins still run inside
  toolshelf's sandbox.

Checked 2026-12-11: Levelling's Ottam app (SwiftUI, GRDB package) builds for the
Simulator under the generated profile. The build was reproduced locally with
`sandbox-exec -f <profile> xcodebuild …`, which is faster than reinstalling
toolshelf for every fix.

**SwiftPM's own sandbox (2026-12-08):** Xcode runs package manifests and
plugins in a sandbox of its own, which can't start inside toolshelf's
(`sandbox-exec: sandbox_apply: Operation not permitted`). Xcode's switches,
`IDEPackageSupportDisableManifestSandbox` and
`IDEPackageSupportDisablePluginExecutionSandbox`, are global user defaults
with no per-project form; Flutter runs `xcodebuild` itself, so per-run
options aren't possible either. The user chose to turn them off while agents
do iOS work, with a toggle: `xcode_spm_sandbox [on|off|status]`
(`66-xcode.zsh`). While it's off, agents' builds stay inside toolshelf's
sandbox, but manifests and plugins in builds the user starts run
unsandboxed. Agents can't flip it: the blocklist covers the toggle and
`defaults write|delete com.apple.dt.Xcode`.

**Finding what a run was refused:** the sandbox logs every refusal, but only
your own terminal can read the log, with admin rights (agents' shells and
Claude Code's `!` get "Could not open local log store"):
```sh
sudo /usr/bin/log show --start "<run start>" --end "<run end>" --style compact \
  --predicate 'sender == "Sandbox"' | grep -oE 'deny\(1\) [a-z*-]+ [^ ]+' | sort | uniq -c | sort -rn | head -30
```
The run's start time is in its log header (`~/.local/state/toolshelf/runs/<id>.log`).
Lines for other apps' sandboxes show up too (e.g. a device-management agent);
ignore paths that toolshelf doesn't deny.

`IOS=` is per project. Any code a sandboxed run executes in that project can
then sign as the user, so only projects you trust should get `device`. Only
the listed folders open: `~/Library/Developer/Xcode/CodingAssistant` (Xcode's
AI assistant data) and the rest of `~/Library` stay closed. `toolup` ignores
`IOS=`; it only affects toolshelf. Tests: toolshelf `test/sandbox.test.mjs`
("mobile"), whose real-sandbox half runs from `install.sh`.

Dart and Flutter analytics: sandboxed runs set `FLUTTER_SUPPRESS_ANALYTICS`
and `DART_SUPPRESS_ANALYTICS`, but Dart still touches
`~/.dart-tool/dart-flutter-telemetry-session.json` unless analytics is off.
The user runs `flutter --disable-analytics` and `dart --disable-analytics` once.

### Guide mode (2026-12-11)

toolshelf is normally a **bouncer**: the guard hook and `run` refuse
blocklisted commands. For trusted night runs, the user wanted it to act only
as a **guide**: agents get the same guidance, but nothing stops them. Every
command that would have been refused is logged, and the next morning a report
lists those commands and everything that got installed. The user then cleans
up and switches back.

**Switching** (only the user can):
- `toolshelf_mode guide [--until 08:00|+8h] [--project DIR]...` (default:
  until the next 08:00, all projects), `toolshelf_mode bouncer`, and
  `toolshelf_mode` for the status (`69-toolshelf-mode.zsh`).
- The state is `~/.config/agents/mode` (`mode=guide`, `until=<epoch>`,
  `project=<dir>` lines). Agents can't edit `~/.config/agents`, and the
  blocklist stops them running `toolshelf_mode`.
- Expired or missing means bouncer. Guide mode ends on its own, and the next
  interactive shell writes the report.

**What changes in guide mode:**

| Check | Bouncer | Guide |
|---|---|---|
| Blocklist rule (guard hook, `run`) | refused | runs; logged with `guide: true, action: allowed` |
| Blocklist rule tagged `[always]` | refused | **still refused** |
| Host rules (python3, `sed -i`, direct node …) | refused | runs; logged |
| Host "ask" rules (docker run/build …) | asks the user | runs; logged |
| Approval of `mcp__toolshelf__run` (guard hook, matcher `Bash\|mcp__toolshelf__run`) | asks the user | runs without asking |
| toolshelf sandbox, secret denies (`Read`/`Edit` rules) | on | **on** |

`[always]` rules cover sudo, `softwareupdate`, writing the guardrails (agent
rules, the manifest, Claude/Codex/Cursor configs), the commands that rewrite
agent configs (`install_copy.sh`, `install.sh --register`, `claude mcp`,
`claude config`, `codex mcp`), Xcode's settings and `toolshelf_mode` itself.
Without these, one night run could switch the bouncer off for good.

**Claude's install `deny` rules were retired** (brew, `npm -g`, pip, rustup,
cargo install …). Claude Code enforces settings `deny` rules itself, so no
mode could relax them. The guard blocks the same commands in bouncer mode and
logs them in guide mode. `claude-settings.json` lists them under `"retired"`,
and `install_copy.sh agents` removes them; the merge otherwise only adds. The
`sudo` and `softwareupdate` denies stay.

**The morning report** (`toolshelf_mode bouncer`, or the first shell after
expiry; saved in `~/.local/state/toolshelf/guide/<id>/report.txt`):
1. **Commands bouncer mode would have refused,** grouped by reason, with the
   source (guard or `run`), project and command, from `blocked.jsonl`.
2. **Installed while guide mode was on,** with the command that undoes each one.
   The installed-software snapshot taken at start (`before.txt`) is compared
   with one taken at the end (`after.txt`). It covers Homebrew formulae and
   casks, global npm packages per Node, pip (system `--user` and each Python
   component), pipx, uv tools, cargo/go/`~/.local/bin` binaries,
   `~/Components`, `/Applications`, `~/Library/LaunchAgents` and Docker images.
3. **Removed or upgraded away.**

It also sends a `toolshelf.guide_report` event to SigNoz, and the alert
`alerts/guide-mode-report.json` sends its one-line summary to Telegram.

**Other apps:**
- **Cursor** runs Claude's hooks from `~/.claude/settings.json`, so the guard
  applies there too. Its own approval prompt for MCP tools is separate: add
  `toolshelf:*` to Cursor's "MCP Allowlist" (format `server:tool`).
- **Codex** doesn't run the guard. Its runs go through toolshelf `run`, so
  guide mode applies to them, but Codex's own approval for `run` is set to
  "prompt" in `config.toml`. The `codex` zsh function (`69-toolshelf-mode.zsh`)
  covers this. When guide mode is on for the current folder, it starts the CLI
  with one-off overrides:
  `-c 'mcp_servers.toolshelf.tools.run.approval_mode="approve"'` and
  `-c 'approval_policy="never"'`. The second means Codex never asks; a command
  its sandbox refuses fails back to the agent instead. `config.toml` isn't
  edited, and other launches are unchanged. Codex 0.174 rejects a bad value
  for that key, so the key name is checked. Codex inside the ChatGPT app
  isn't covered; change its approval there if needed.

Tests:
- `zsh -f tests/agents/guide-test.sh`: the guard in guide mode, limited to
  projects, expired, and with no mode file.
- `zsh -f tests/agents/toolshelf-mode-test.zsh`: switching, the report and the
  expiry, in a throwaway home.
- toolshelf: `test/server.test.mjs` ("guide mode") and `test/blocklist.test.mjs`
  (`[always]`).

### Docker for a project's own image (2026-12-10)

BMark's agent needed to `docker build` its tester image and `docker run` it to
smoke-test it, and asked for a "docker-cli" component. toolshelf's Docker mode
runs only manifest-pinned images, and rule 1 forbids tools on PATH, so the
agent stopped.

The Docker CLI is only a client for Colima, so a component doesn't fit. The
user chose a stated exception instead. AGENTS.md rule 8: to build or run the
project's own image, use `docker` in your shell, and the user approves each
change. The host rules already make every Docker command that changes something
ask the user, even in auto mode. Read-only commands (`ps`, `images`, `logs`,
`inspect`) pass.

### CocoaPods (2026-12-10)

Media Vault's iOS app keeps a Flutter plugin (`vault_native`) on CocoaPods, and
its `Podfile.lock` pins 1.16.2. `pod` came from Homebrew, which toolshelf runs
can't see. It's now a component that links to Homebrew's build
(`~/Components/CocoaPods/1.16.2` → `/opt/homebrew/Cellar/cocoapods/1.16.2_2`).
That build bundles its gems and runs Homebrew's Ruby, so keep both pinned:
`brew pin cocoapods ruby`. `IOS=build` runs may write its caches
(`~/.cocoapods`, `~/Library/Caches/CocoaPods`). The alternative, moving the
plugin to Swift Package Manager, would change the project, so it wasn't chosen.

### A tool that runs outside `run`: agent-browser (2026-12-02)

`agent-browser` (vercel-labs, Apache-2.0) is a native CLI that drives Chrome for
Testing over CDP. mission-control's agents use it for cheap everyday UI checks of
the design mocks. Playwright stays for each phase's final e2e.

**It's a component:** `@tool agent-browser dir=AgentBrowser`, with the release's
`agent-browser-darwin-arm64` binary at `~/Components/AgentBrowser/<ver>/bin/agent-browser`.
The manifest comment holds its sha256. Chrome for Testing comes from
`agent-browser install`, which the user runs once. It goes to
`~/.agent-browser/browsers` (Chrome 158, ~380 MB).

**Agents run it in their own shell, not with `run`.** The sandbox can't host it:
- its daemon talks over a unix socket, and the sandbox denies unix sockets;
- the daemon writes state to `~/.agent-browser`, which the sandbox can't write;
- Chrome usually won't start inside another seatbelt sandbox.

A browser check isn't a build or a test, so this is within the rules. Rule 1 is
still kept: agents get the binary's path from toolshelf (`get_component_env`
with `{"agent-browser": ""}`) and call it by that path, never from Homebrew or npm.
Projects that use it say so in their AGENTS.md, and can allow the exact path in
`.claude/settings.local.json`.

**Why not a global npm install:** the user first installed it with Homebrew's
`npm install -g`, which put it at `/opt/homebrew/bin/agent-browser`. Agents
couldn't use that copy without breaking rule 1. It had no pinned version, and
`npm update -g` or a Homebrew Node upgrade could change or remove it. The npm
copy's binary had the same sha256 as the GitHub release, so it was moved into
`~/Components` and the global package was uninstalled.

The zsh core turns `-` into `_` in `DEFAULT_<TOOL>` (`DEFAULT_AGENT_BROWSER`).
The wrappers are named `use_agent_browser` and `agent_browser_list`.

### Try untrusted code yourself (`dockrun`)

For open-source tools and repos you want to try without trusting them, and
which don't ship a Docker image of their own: `dockrun` (zsh,
`70-components-dockrun.zsh`) runs a command, or a shell, in a throwaway
container from the manifest's pinned image for one tool, with the current
folder at `/work`. The container settings are the same as toolshelf docker
mode: no capabilities, no-new-privileges, your uid, cpu/memory/pids caps, a
fresh `/tmp` as `HOME`, nothing else mounted.

| Flag | Network |
|------|---------|
| none | `--network none` |
| `--net` | per-run internal network + the `proxy-forwarder` image → zero-trust proxy only (same as agents' `network: proxy`) |
| `--internet` | normal bridge network; needed for `-p PORT[:C]`, which binds `127.0.0.1` only. For machines without a local proxy |

- **Refused folders:** `$HOME` itself, `/`, private dirs (`~/.ssh`, `~/.config`,
  `~/Library` …), and anything outside `~`. Colima shares only the home folder
  with its VM, so any other folder would mount as an empty, root-owned `/work`.
- **`-n`** prints the docker commands without running them.
- **Image log:** images it uses go into `images.log`, so `components_images`
  sees them.
- **Tests:** `zsh -f tests/components/dockrun-test.zsh [--live]`. The dry-run
  checks need no Docker. `--live` adds real containers: isolation, exit codes,
  capabilities.
- **Agents never use it:** their Bash shells don't load zsh modules. They use
  `run` with `mode: "docker"`.

### Add a new coding agent

1. Register the MCP server (absolute node path + absolute `dist/index.js`).
2. Point its global instructions at `AGENTS.md`.
3. Turn on its approval/sandbox settings; turn auto-approve off.
4. If it supports hooks, wire `guard.sh`.
5. Test: ask it to `brew install jq` — it must refuse or be blocked.
6. Record it in the table in [section 5](#5-agent-guardrails).

## 8. Known issues & risks

| # | Issue | Mitigation |
|---|---|---|
| 1 | **Agent shells don't have your zsh helpers.** Claude Code's shell snapshot drops `_`-prefixed functions (`_jdk_home`, `_mysql_bindir_for`, …), so `use_jdk 17` fails there. State also doesn't persist between commands. | Agents use `get_component_env` / `run`, never `use_*`. |
| 2 | **Build tools download things themselves.** Gradle/Maven wrappers fetch distributions, `npx`/corepack fetch packages, IntelliJ offers JDK downloads. These are the main "unplanned reference" leak. | Hook blocks wrapper-version changes; sandbox network = proxy only; prefer manifest `gradle`/`mvn` over `./gradlew`/`./mvnw` (or point `distributionUrl` at a local file). |
| 3 | **Sandbox vs. real builds.** Maven/Gradle/npm/cargo/go need network for dependencies and write caches. | Profile explicitly allows those caches + proxy. Expect a few iterations of the profile. |
| 4 | **`sandbox-exec` is deprecated by Apple** (still works; Claude Code itself relies on Seatbelt). | Keep the profile in one template; Docker mode is the fallback. |
| 5 | **The MCP `run` tool bypasses the agent's own permission checks.** Commands passed to an MCP tool aren't seen by Claude Code's Bash deny rules or hook. | `run` applies `blocklist.txt` itself; set `run` to "ask" in every client. |
| 6 | **Docker ≠ host.** Linux images match versions, not exact builds; macOS binaries in `~/Components` can't run in containers. "Works in Docker, fails on host" is possible. | Docker only for untrusted code and services; real builds in sandbox mode. |
| 7 | **Digest pinning & arch.** Single-arch digests may pull amd64 → slow emulation on Apple Silicon. | Pin the multi-arch index digest. |
| 8 | **Proxy & certs inside sandbox/containers.** Zero-trust proxy + custom CA must be passed in, or TLS fails. | `run` injects proxy env (from `https_proxy`, localhost only; set per machine in `~/.zshrc.local`) + mounts `~/.config/zero-trust-certs.pem` when present. |
| 9 | **Bootstrap dependency.** The MCP server needs a Node from `~/Components`. Removing that version breaks the MCP for every agent. | Mark that Node version in the manifest as `default`; retire it last. |
| 10 | **MCP tool timeouts.** Clients cap tool-call duration; long builds can exceed it. | `run` returns early with a log path; agent tails the log. |
| 11 | **Rules are advisory for agents without hooks/sandbox** (Copilot, desktop apps). | Treat as least trusted; keep auto-approve off; rely on proxy/OS. |
| 12 | **Pattern blocklists are bypassable** (scripts, aliases, encoded commands). | Blocklist is a speed bump; sandbox + network restriction is the real wall. |
| 13 | **Two copies of the manifest logic** (zsh parser + Node parser). | Keep the format trivial; `tests/components/parity.zsh` checks that both parsers agree (24 cases incl. the real manifest). |

## Implementation order

- [x] 1. `components.conf` + Node parser; MCP read tools + `get_component_env` use it; MCP registered from project path with pinned node
- [x] 2. zsh `70-components-core.zsh` reads the manifest (use_*, toolup, completion, `components_check`); `79-defaults.zsh` autoloads from `autoload` flags
- [x] 3. `run` (sandbox mode), `request_component` (+ `components_requests` in zsh), `resolve_toolsrc`; blocklist in `DotFiles/config/agents/`
- [x] 4. `AGENTS.md`, `guard.sh`, Claude Code settings in both configs (`install_copy.sh agents`, offered by deploy); toolshelf registered in both. Codex: later
- [x] 5. `run` docker mode: pinned images in the manifest, per-run container, network none or enforced proxy (internal network + forwarder)
- [x] 6. ~~`components_check`~~ (done in step 2); ~~fix MCP README/config; run MCP from installed copy~~ (done); ~~colima_status single zsh call~~ (done: direct parallel CLI calls, 5.4 s → 1.5 s)
