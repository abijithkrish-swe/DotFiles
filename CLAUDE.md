# Developer Environment — Configured Dotfiles

> This file describes the user's shell environment and dev tool setup.
> Copy to `~/.claude/CLAUDE.md` for global context, or place in a project root.

## Shell Environment

The user runs a **modular Zsh** setup. Configuration lives in `~/.zsh.d/*.zsh` (numbered files loaded in order). The repo source is at `~/Projects/Personal/zshrc/configured/`.

Layout: `DotFiles/zsh.d/` (modules), `DotFiles/config/` (XDG configs), `Docs/` (UserGuide, Components, Advanced, AgentComponents — agent/MCP design & runbooks), `install_copy.sh` (installer).

## Dev Tool Management (Component System)

All tools are installed under `~/Components/<Tool>/<Version>/`. **Only versions listed in the manifest `~/.config/components/components.conf` can be used.** It is the approved list (source: `DotFiles/config/components/components.conf`). Shell functions, `toolup`, login defaults, tab completion and the `toolshelf` MCP server all read it. An unlisted folder on disk is rejected. Design: `Docs/AgentComponents.md`.

**AI agents:** don't use the `use_*` functions; they depend on zsh helpers that agent shells don't load. Use the `toolshelf` MCP: `list_components`, `get_component_env` (prefix commands with its exports), `resolve_toolsrc` (a project's pinned versions), and `run`, which runs builds and tests in the macOS sandbox (project-only writes, proxy-only network, no secrets). For untrusted code, use `run` with `mode: "docker"`: a throwaway container from a pinned image, with no network unless `network: "proxy"`. Never install or upgrade tools. For a missing version, call `request_component` and tell the user, who reviews it with `components_requests`.

Activation is via **`use_<tool> [version]`**. The version can be exact or a unique prefix on a segment boundary: `17` → 17, `3.9` → 3.9.12, `22` → 22.21.1, but `2` is rejected rather than guessed. With no version it uses the manifest default; `off` deactivates. Inverse aliases (`<tool>_use`) exist for nearly all tools.

```
use_jdk 17          # Sets JAVA_HOME, updates PATH (aliases: jdk, jdk_use, jdk11/17/25, jdkoff)
use_maven 3.9       # Sets M2_HOME, MAVEN_HOME (alias: maven_use)
use_gradle 8.14     # Sets GRADLE_HOME (alias: gradle_use)
use_ant 1.9         # Sets ANT_HOME (alias: ant_use)
use_python 3.15     # PATH only — no PYTHONHOME (venv safe). Alias: python_use, py
use_node 22         # PATH only (alias: node_use)
use_pnpm            # PATH only; standalone pnpm binary (alias: pnpm_use)
use_go 1.27         # Sets GOROOT (alias: go_use)
use_rust            # PATH only; CARGO_HOME is $XDG_DATA_HOME/cargo (alias: rust_use)
use_redis 7         # PATH + start/stop (alias: redis_use)
use_mysql 8         # PATH + MYSQL_HOME/data dirs + start/stop (alias: mysql_use)
use_protoc 25       # PATH only (aliases: protobuf_use, use_protobuf)
use_agent_browser   # PATH only; native browser CLI, Chrome in ~/.agent-browser (alias: agent_browser_use)
use_flutter 3.50    # Sets FLUTTER_ROOT; PATH has flutter + its dart (alias: flutter_use)
use_cargo_ndk       # PATH only; `cargo ndk` for Android, next to use_rust (alias: cargo_ndk_use)
use_cocoapods       # PATH only; `pod` (link to Homebrew's build, keep `brew pin cocoapods ruby`) (alias: cocoapods_use)
use_neovim          # PATH only; `nvim` (link to Homebrew's build, keep `brew pin neovim`) (alias: neovim_use)
```

Installed now: JDK 11/17/25/26.0.2 (no 21; plan is 17 → 25), Maven 3.9.12/4.0.0-rc-5, pnpm 12.20.0, Gradle 8.14.4/9.3.1/9.5.1, Ant 1.9.6/1.10.7, Node 20/22/24/25/26, Go 1.24.5/1.27.4, Rust 1.99.1 (+ cargo-ndk 4.1.2; Android rust-std for arm64-v8a, armeabi-v7a and x86_64; iOS rust-std for `aarch64-apple-ios` (devices) and `aarch64-apple-ios-sim` (Simulator), linked with Xcode; NDK from Android Studio's `~/Library/Android/sdk`, which toolshelf runs may read), Python 3.15.2, Protobuf 3.16.3/25.5, Redis 6.2.14/7.4.5, MySQL 5.7.30/8.0.43, agent-browser 0.45.0, CocoaPods 1.16.2 (a link to Homebrew's build; `.toolsrc` `IOS=` opens its caches to toolshelf runs), Neovim 0.12.0 (also a link to Homebrew's build), Flutter 3.50.1 (a git checkout of the stable tag; never `flutter upgrade`/`channel`/`precache`, which are blocklisted: a new version is a new folder). Run `components_check` for the live list. agent-browser is the one tool agents run in their own shell instead of `run`: its daemon's unix socket and Chrome don't work in the sandbox. Agents get its path from `get_component_env` (`Docs/AgentComponents.md`, "A tool that runs outside run"). Docker is the other exception (AGENTS.md rule 8): to build or run a project's own image, agents use `docker` in their own shell, and the guard asks the user to approve every command that changes something.

Each tool also has:
- `<tool>_list`: approved versions with default/autoload flags, plus broken or unapproved folders.
- `<tool>_clear`: deactivate.

Shared commands: `components_status` (what's active; alias `status_components`), `components_check` (health of the whole manifest), `components_brew [--update]` (versions that are links to Homebrew's builds, like CocoaPods and Neovim: broken links, missing pins, newer versions with the unpin → upgrade → link → manifest → deploy → pin steps; read-only, `70-components-brew.zsh`, test `tests/components/brew-test.zsh`), `components_requests [clear]` (versions agents asked for), `toolshelf_report [days]` (what agents ran via toolshelf and what the guard hook or `run` blocked; read-only), `dockrun [--net|--internet] [-p PORT] [-n] <tool>[=ver] ['cmd']` (the user's own way to try untrusted code: a throwaway container from the version's pinned image, current folder at `/work`, no network by default, `--net` = proxy only; `70-components-dockrun.zsh`; not for agents, which use toolshelf `run` with `mode: "docker"`), `components_images [prune]` (pinned Docker images: pulled or not, sizes; `prune` removes only retired pins, never your own images), and `components_reload`. Reload is rarely needed: edits to the manifest are picked up automatically.

Redis/MySQL extras: `redis_start`/`redis_stop` (aliases `rstart`/`rstop`/`rcli`); `mysql_start`/`mysql_stop`/`mysql_restart`/`mysql_cli`/`mysql_current`.

### Adding or updating a component

1. Unpack to `~/Components/<Dir>/<version>/`.
2. Add `<tool> <version>` to `DotFiles/config/components/components.conf`, plus `default`/`autoload` if wanted.
3. Deploy with `install_copy.sh deploy`, then check with `components_check`.

Changing the manifest *format* (the parser in `70-components-core.zsh` or toolshelf's `components.ts`) means changing both, then running `zsh -f tests/components/parity.zsh`, which must pass.

A new tool type also needs a `@tool` line, and a ~15-line `7x-<tool>.zsh` wrapper over `components_activate`. Its `use_<tool>` must end with `return 0`: the version line it prints last can fail (e.g. `cargo-ndk --version` exits 1 unless called as `cargo ndk`), and `toolup` would count that as a failed activation. Check: `zsh -f tests/components/wrapper-return-test.zsh`.

### Per-Project Versions (.toolsrc)

Projects can pin tool versions via a `.toolsrc` file in the project root, then run `toolup` to apply. The same approval and prefix rules apply. An empty value skips that tool. `toolup` returns 1 and lists anything that failed.

```ini
JDK=17
MAVEN=3.9.12
GRADLE=8.14
NODE=22
GO=1.27
FLUTTER=3.50
CARGO_NDK=4.1
PNPM=12
AGENT_BROWSER=0.45
COCOAPODS=1.16
NEOVIM=0.12
ANDROID_NDK=28.2   # an NDK in Android Studio's SDK (not a component): ANDROID_HOME / ANDROID_NDK_HOME
IOS=device         # toolshelf only (toolup ignores it): build = Xcode caches + Simulator; device = + signing (keychain) + iPhones
RUST=1.99
REDIS=7.4
ANT=1.9.6
PROTOBUF=25.5
PYTHON=3.11
MYSQL_DEFAULT_VER=8.0.43   # active MySQL client version
MYSQL_START_VER=8.0.43
PATH_PREPEND=/some/dir
EXPORT=FOO=bar
```

`toolup` resets PATH to baseline (Homebrew + system) before applying directives. There is also `mkbin` to create and prepend a project-local `.bin/`.

## Default Versions

Set in the manifest, not in zsh. `default` is used when no version is given, and is exported as `DEFAULT_<TOOL>`. On interactive login, `79-defaults.zsh` activates `autoload` versions (`use_<tool>`: PATH, env vars, status). For `onpath` versions it only puts the bin dir on PATH, without activating them or starting anything.

- Autoload: JDK 11
- On PATH only: MySQL 8.0.43 client (for remote instances; no `MYSQL_HOME`/socket set, server not started)
- Defaults: JDK 11, Maven 3.9.12, Gradle 8.14.4, Ant 1.10.7, Node 20.19.5, pnpm 12.20.0, Go 1.27.4, Rust 1.99.1, Python 3.15.2, Protobuf 3.16.3, Redis 7.4.5, MySQL 8.0.43, agent-browser 0.45.0, Flutter 3.50.1, Neovim 0.12.0

## Key Paths

| Purpose | Path |
|---------|------|
| Components root | `~/Components/` |
| Shell modules | `~/.zsh.d/` |
| App configs | `~/.config/` (starship, git, tmux, fzf, docker, colima, secrets) |
| Cache/state | `~/.zshcache/` (history, zcompdump, zoxide, mysql_history, viminfo) |
| Secrets vault | `~/.config/secrets/vault.store` |
| Local overrides | `~/.zshrc.local` (loaded by `99-local-overrides.zsh`) |

XDG vars (`XDG_CONFIG_HOME`, `XDG_DATA_HOME`, `XDG_CACHE_HOME`, `XDG_STATE_HOME`) are exported. `~/.local/bin` is added to PATH if it contains anything.

## History

Separate history per environment — normal terminal, VS Code, IntelliJ, and Eclipse each write to their own file in `~/.zshcache/`. Normal terminals share history live (`SHARE_HISTORY`); IDE terminals use `INC_APPEND_HISTORY` only (no live sharing) to keep IDE noise out.

## Secrets Vault (`65-secrets-vault.zsh`)

Per-secret AES-256-CBC encryption (PBKDF2, base64-stored) in `~/.config/secrets/vault.store`. No plaintext temp files at any point. The password reaches `openssl` through a pipe (`-pass fd:3`), never argv or a here-string temp file. `show_secret` prints only the value on stdout (prompt and errors on stderr), so `$(show_secret KEY)` and `use_secret` capture exactly the secret, and a wrong password fails instead of returning garbled bytes. Tests: `zsh -f tests/vault/vault-test.zsh`.

- `add_secret [KEY] [VALUE] [PASS]` — prompts if args omitted
- `show_secret KEY` — prints decrypted value
- `use_secret KEY` — exports decrypted value as env var
- `delete_secret KEY` — remove entry
- `vault_load` — bulk-load multiple secrets
- `vault_ls` — list keys (alias)

Never hardcode secrets; use the vault or environment variables.

## Other Functionality

### Git helpers (`60-aliases`, `61-aliases-extras`, `62-git-sync`)

- Aliases: `gs` (status -sb), `ga`, `gcm`, `gc`, `gp`, `gl` (graph log), `undo` (soft reset HEAD~1), `unpushed`, `please` (sudo last command), `update` / `rebasem` (rebase master), `rebasei`, `stash`, `branch`, `push` (force push — careful).
- Sync flows:
  - `syncm` — stash, checkout master, fetch, pull --rebase
  - `syncc` — stash, pull --rebase current branch, stash pop
  - `syncs` — stash, update master, rebase current onto master, stash pop

### toolshelf modes (`69-toolshelf-mode.zsh`)

`toolshelf_mode [status | guide [--until 08:00|+8h] [--project DIR]... | bouncer | report [ID]]`. **Bouncer** (normal): the guard hook and toolshelf `run` refuse blocklisted commands. **Guide** (trusted night runs; default until the next 08:00, all projects): those commands run and are logged (`blocked.jsonl`, `guide: true`), and the guard, which asks before each `mcp__toolshelf__run` in bouncer mode, lets it run without asking. Blocklist rules tagged `[always]` still block (sudo, guardrail writes, config CLIs, Xcode settings, `toolshelf_mode`), and the sandbox and secret denies don't change. Starting guide mode snapshots what's installed. Ending it (`bouncer`, or the first shell after it expires) writes a report: overridden commands, plus installs and removals with their undo commands, and sends a Telegram alert. State: `~/.config/agents/mode` (agents can't write it, and the command is blocklisted). Design and the full table: `Docs/AgentComponents.md`, "Guide mode". Tests: `zsh -f tests/agents/guide-test.sh`, `zsh -f tests/agents/toolshelf-mode-test.zsh`.

Shared server (opt-in): toolshelf can also run as one local HTTP server, kept up by launchd (two agents that take turns, `com.toolshelf.mcp.a`/`.b`; `127.0.0.1:7341`, token in `~/.config/toolshelf/token`). The user installs it with `install.sh --http`. Every install hands over at once: the new server takes the port, and the old one finishes its running calls, so calls never wait for an install. Claude Code connects over HTTP with a headers helper; Codex, Cursor and the Claude app use `--bridge`. Design, switch-over, rollback and token rotation: `Docs/AgentComponents.md`, "toolshelf as one local server".

### Xcode (`66-xcode.zsh`)

`xcode_spm_sandbox [on|off|status]`: SwiftPM's own sandbox (for package manifests and plugins) can't start inside toolshelf's, so agents' iOS builds need it `off`. It's a global Xcode setting, with no per-project form, and while it's off your own Xcode builds run manifests and plugins unsandboxed too. Turn it `on` when agents aren't doing iOS work. Agents can't change it (blocklisted, with `defaults write com.apple.dt.Xcode`).

### Colima / Docker (`63-colima.zsh`)

`costart` (start with kubernetes), `corest`, `costop`, `codrop` (delete VM), `colist`, `couse` (set docker context), `coinfo` (status summary). Nothing auto-starts. `costart_lite` starts without Kubernetes. Both start with `--mount-inotify=false`: Colima's file watching of all of `~` kept dockerd at ~120% CPU, so containers get no file-change events (a hot-reloading dev server inside Docker must poll). `docker_usage` shows memory per container, disk use, images by repository, unused volumes and stopped containers (read-only); `docker_clean cache|dangling|images <repo> [N] [-n]|containers [--keep a,b] [-n]|volumes` removes what you choose, asks first, and keeps images pinned in the manifest or used by a container (by name or image ID, including pins pulled by digest) and SigNoz volumes. Afterwards the user runs `colima ssh -- sudo fstrim -av` to return the freed space to macOS: the VM disk file (`~/.config/colima/_lima/_disks/colima/datadisk`) never shrinks on its own.

### Observability (`64-openobserve.zsh`, `64-observability.zsh`)

**Moving from SigNoz to OpenObserve (started 2026-12-25).** OpenObserve 1.3.0 (open source) runs natively behind an OpenTelemetry Collector (contrib 0.167.0), both components started by launchd: `oo_setup`, `oo_status`, `oo_start`/`oo_stop`/`oo_restart`, `oo_logs`, `oo_signoz_copy on|off`, `oo_new_token`, `oo_uninstall`. Agents still send to `127.0.0.1:4317/4318`, now the collector. It adds the service-account login from `~/.config/secrets/openobserve-ingest` (never read it) and routes logs and traces to one stream per agent. UI `http://localhost:5080`, config `DotFiles/config/openobserve/`, data `~/.local/share/openobserve`, 2 years kept. How OTLP lands there, and why: `Docs/Observability.md`, "OpenObserve". Test: `tests/openobserve/setup-test.zsh` (toolshelf, tools `openobserve` + `otelcol`). History from SigNoz: `oo_signoz_export` then `oo_import` (done 2026-12-25; counts matched). Dashboards: built for both backends (below). Alerts → Telegram: `oo_alerts setup | load | test | list` (`DotFiles/config/openobserve/alerts/`, test `tests/openobserve/alerts-test.zsh`, tools `openobserve` + `python`). Home-lab copy: `oo_lab_export` (personal.tar.gz + work-claude.tar.gz). SigNoz retired 2026-12-26 (`obs_down`; images removed); its volumes and `obs_backup` copies stay until the lab import is verified.

Self-hosted SigNoz on Colima, local only: `obs_start`, `obs_status`, `obs_stop`, `obs_down`, `obs_logs`, `obs_forge`. UI `http://localhost:18080` (set by a JSON patch in the casting), its own OTLP on `localhost:14317` (gRPC) / `14318` (HTTP), moved off 4317/4318 for the collector.
- **Casting:** `DotFiles/config/signoz/casting.yaml`, deployed to `~/.config/signoz/`. Every image is pinned by digest, and SigNoz's stats reporter and analytics are off.
- **Compose files:** `obs_forge` generates them with SigNoz's `foundryctl`, run offline in a container from the manifest's `@image foundryctl`, into `~/.local/share/signoz/pours/`. It refuses unpinned images.
- **Data:** docker volumes `signoz-*`.
- **First run:** create the admin account in the UI. Until then SigNoz doesn't configure its collector, and OTLP doesn't answer.
- **History:**
  - ClickHouse memory is capped at 2.5 GB by a casting patch.
  - Retention is set to 90 days in the UI.
  - `obs_rollups` keeps daily counts, tokens and cost forever (`rollup.*`, read with `FINAL`).
  - `obs_backup` saves ClickHouse BACKUP + pg_dump to `~/.local/share/signoz/backups/` and copies them to the folders in `$OBS_BACKUP_DIRS` (set in `~/.zshrc.local`; a folder symlinked into iCloud works).
  - `obs_restore <folder>` restores on this Mac or a new one (same pinned images; a failed restore rolls back).
  - Details: `Docs/Observability.md`, "Keeping history". Test: `zsh -f tests/signoz/history-test.zsh`.

Help: `devhelp observability`. What Claude Code reports, every setting and why (and the two left off): `Docs/Observability.md`. Antigravity CLI (`agy`, in `~/.local/bin`) reports through undocumented `ANTIGRAVITY_OTEL_*` variables exported in `64-observability.zsh` (traces and log events, `service.name=antigravity-cli`, `agent.config=antigravity`, no prompt text); its status line is `DotFiles/config/antigravity/statusline.sh`, enabled in `~/.gemini/antigravity-cli/settings.json`. Cursor (the app) has no OpenTelemetry export: its agent hooks call `DotFiles/config/cursor/otel-hook.sh` (listed in `DotFiles/config/cursor/hooks.json`, copied to `~/.cursor/hooks.json`), which sends one log record per event (turn tokens, model, status, cost estimate, project; never prompt text) as `service.name=cursor`. Dashboards compare all five agents (ai-usage → "Which agent"); alerts in `DotFiles/config/signoz/alerts/` cover each one. Building the dashboard and alerts (tested queries, concepts): `Docs/ObservabilityDashboards.md`. Ready-made dashboards: `DotFiles/config/dashboards/{signoz,openobserve}/*.json`, generated by `build.mjs` from one panel list and `sql/<backend>/*.sql` (SigNoz: New dashboard → Import JSON; OpenObserve: toolshelf `telemetry_config put` with `definition_file`). Teammate kit (Claude Code → their own OpenObserve, no collector, per-signal headers, folder hook, `lookup.sh`, the ai-spend dashboard without the personal Waiting tab): `Kits/openobserve-claude/`, zip with `sh Kits/openobserve-claude/build.sh` (→ `dist/`), test `zsh -f tests/kit/openobserve-claude-test.zsh` (toolshelf, tool `openobserve`).

### tmux (`46-tmux.zsh`)

Smart session: `tm [name]` (attach or create; defaults to `main`). `tl` list, `tk <name>` kill, `tka` kill server. Splits: `tms` (vertical), `tml` (horizontal). Forces XDG config at `~/.config/tmux/tmux.conf`.

Keys:
- `C-b Tab` jumps to the last session. `C-b H/J/K/L` resizes.
- `C-b c` and the splits open in the current pane's folder.
- Copy mode uses vi keys (`v`/`y`, mouse drag), and copies go to the macOS clipboard (`copy-command pbcopy`).
- Windows renumber when one closes.

Tools in `~/.config/tmux/bin` (appended to PATH):
- `tmux-check` reports whether the running server matches `tmux.conf`, with fixes.
- `tmux-snapshot` saves sessions, windows, folders and Claude conversations into a restore script. It handles any Claude config (e.g. `myclaude`) by reading each process's `CLAUDE_CONFIG_DIR`, and keeps the newest 5 snapshots (`TMUX_SNAPSHOT_KEEP`).
- Restore with `zsh ~/.local/state/tmux-snapshots/latest.zsh`.

### fzf (`44-fzf.zsh`) — opt-in toggles

Off by default. Set before sourcing zshrc:
- `ENABLE_FZF_BASICS`, `ENABLE_FZF_INTERMEDIATE`, `ENABLE_FZF_ADVANCED`
- `ENABLE_FZF_CTRL_R` (history), `ENABLE_FZF_CTRL_T` (file picker), `ENABLE_FZF_ALT_C` (cd)
- `ENABLE_FZF_PREVIEW` (bat preview pane)

Auto-prefers `fd` then `rg` for the default file source.

### Other tooling integrations

- **zoxide** (`z` command) and **direnv** auto-init if installed (`40-navigation-search.zsh`).
- **eza/bat/fd** alias overlays (`41–43`).
- **starship** prompt (toggle `ENABLE_STARSHIP`, default on).

### devhelp system (`zz-devhelp.zsh`)

`devhelp <topic>` shows cheatsheets. Topics auto-loaded from `~/.zsh.d/help/*.zsh`. Available: `ant`, `bat`, `cleanup` (disk, memory and CPU by hand; full playbook `Docs/MacCleanup.md`), `colima` (incl. `docker_usage`/`docker_clean`), `components` (approved versions, manifest flags), `docker-basics`, `eza`, `fd`, `fzf-basic/intermediate/advanced`, `git`, `git-advanced`, `go`, `gradle`, `jdk`, `k8s`, `maven`, `mysql`, `node` (incl. pnpm), `obs`, `protobuf`, `python`, `redis`, `rust`, `secrets`, `tmux`, `toolshelf` (running projects via agents: sandbox vs docker mode), `vim`, `vim-advanced`, `default`. Every user-facing command must appear in a topic: `zsh -f tests/help/devhelp-coverage.zsh`. List with `devhelp_list`.

### Proxy (`01-security.zsh`, `~/.zshrc.local`)

The repo sets no proxy. A machine's own proxy helper appends `http_proxy`/`https_proxy`/`no_proxy` to `~/.zshrc`; `install_copy.sh deploy` offers `[m]` to move them into `~/.zshrc.local` (never in the repo). `01-security.zsh` only sets `NODE_EXTRA_CA_CERTS` when `~/.config/zero-trust-certs.pem` exists. toolshelf and `dockrun --net` use whatever `https_proxy` is set (localhost only).

### Device setup, Linux and WSL (`install_copy.sh setup`; branch `feature/linux-support`, not merged)

`setup` is a wizard for any device (macOS, Linux, WSL): detects the machine, asks to check installed tools, asks what's wanted, shows a plan that can be edited by number, saves, deploys. **The repo holds choices, never device details** (no hostnames, user names or machine-specific lists): answers are in `~/.config/dotfiles/device.conf`, and `deploy` turns them into `device.zsh` next to it, read by `05-platform.zsh` (`DOTFILES_DEVICE`, `DOTFILES_SKIP`). Code: `DotFiles/setup/wizard.sh`; optional parts: one line each in `DotFiles/setup/features.conf`; settings with values (components folder and list, tool caches, history, keys, editor, low memory, agent rules, git login, proxy): `W_SETTINGS` in the wizard.

- **No `device.conf`:** a Mac deploys everything, as before setup existed; Linux verbs stop and ask for `setup`.
- **`agents=direct`** (no toolshelf) deploys `DotFiles/setup/agents-direct/` over `config/agents/`. On such a device its `~/.config/agents/AGENTS.md` replaces the toolshelf rules in this file: agents run tools directly, installs ask, `sudo`/`apt`/`curl | sh`/keys are blocked, and `claude-push-guard.pl` asks before pushes to `main`/`master` and blocks force pushes.
- **Grok, Antigravity and Codex** (`agents=direct` only): `install_copy.sh agents` gives each a hook that runs `agent-guard.pl`, which uses the same guards and rules as Claude Code. Codex skips the hook until the user trusts it (`/hooks`), silently in `codex exec`; `agents` says whether it is on. Keep the hook line stable: a changed one needs trusting again. Tests: `tests/agents/agent-guard-cases.txt` (in the setup test) and `sh tests/agents/live-guard-test.sh` (the real CLIs with a fake model; run it after updating one). On a toolshelf device they get no guard: Grok runs Claude Code's `guard.sh` hook, but that ignores Grok's tool name.
- Tests: `sh tests/setup/setup-test.sh` (no Docker), `sh tests/linux/debian-test.sh` (Docker), and on the Mac `zsh -f tests/linux/macos-parity.zsh` and `tests/installer/deploy-test.zsh`: a Mac without setup must stay identical.

Details: `Docs/Setup.md`, `Docs/Linux.md`.

### Installer (`install_copy.sh`)

Verb-based; no verb prints usage and changes nothing.

- `deploy [--force]` — repo → `$HOME`. Reviews local drift first (fold back to repo or discard); when `~/.zshrc` is the repo version plus lines appended by apps, it also offers `[m]`, which moves those lines to `~/.zshrc.local` (no duplicates, backed up) and handles text glued onto the last line, backs up touched home paths to `Backup/<ts>/home/`, then applies: `~/.zshrc`/`~/.vimrc` copy, `~/.zsh.d/` mirror (deletes stale), `~/.config/<x>/` merge. `--force` skips review and confirmation. Folding copies the whole home file over the repo one, so when the repo also has lines home lacks, the review lists the repo-only and home-only lines first and fold-all stops to ask; the safe answer then is `q`, add the home-only lines to the repo, and deploy again. `sync` shows the same warning before `<`/`>`.
- `sync [--force]` — bidirectional reconcile, no side authoritative. Per change: `>` repo→home, `<` home→repo, `x` delete, `s` skip, `q` quit. For a `~/.zshrc` with app-appended lines, `m` moves them to `~/.zshrc.local`, then restores the repo version. Whichever side gets overwritten is backed up first (`Backup/<ts>/home/` or `Backup/<ts>/repo/`).
- `backup list | show [ts] | create | restore [ts]` — snapshots under `Backup/<ts>/`.
- `identity` — prompts for this machine's git identity (default + optional per-folder, e.g. `~/Projects/Personal`); stored in `~/.config/git/identity` + `identity.d/`, never in the repo. `deploy` offers it when missing; `[user]` folded back into the repo config is stripped. Other per-machine git settings (e.g. this Mac's absolute credential-helper path) go in `~/.config/git/local`, included last.
- `agents` — merges agent guardrails into every Claude Code config (`~/.claude` and `~/.config/claude-personal`, the one `myclaude` uses):
  - `settings.json` gets toolshelf permissions (read tools allowed, `run` asks), a short allowlist of read-only Bash commands (`docker image inspect`, `colima status`, `shasum` …), install-command denies, edit denies on the rules themselves (`~/.config/agents/**`, `~/.config/components/**`, Claude `settings*.json`, and the other apps' rules/MCP configs: `~/.codex/{AGENTS.md,config.toml,rules/}`, the Claude app's config, `~/.cursor/mcp.json`; plus a read deny on `~/.codex/auth.json`; Bash writes there are blocklisted too, so change them in this repo and deploy), and a `PreToolUse` Bash hook, `~/.config/agents/guard.sh`, which enforces `~/.config/agents/blocklist.txt`. It also gets the status line, `~/.config/agents/claude-statusline.sh` (refreshed every 5 s): model, then `wt:<name>` in a linked git worktree and the branch, then context and 5h/7d limits (test `zsh -f tests/agents/claude-statusline-test.zsh`). Claude-only files in `~/.config/agents/` start with `claude-`; they live there because deploy backs that folder up and agents can't edit it. It also gets sound hooks: `Notification` plays Sosumi when Claude needs input or approval, and `Stop` plays Glass when a reply is done. And `SessionStart`/`UserPromptSubmit` run `~/.config/agents/claude-folder-hook.sh`, which sends the session's folder (never the prompt) so dashboards can name projects without a git remote (`Docs/Observability.md`, "Project names").
  - `CLAUDE.md` gets an import of `~/.config/agents/AGENTS.md`.
  - Codex (CLI and Codex in the ChatGPT app), if `~/.codex` exists: a copy of `AGENTS.md` at `~/.codex/AGENTS.md`, since Codex has no import. It's backed up when it differs.

  It merges only, makes a backup first, and is safe to re-run. `deploy` offers it.
- `mission-control [--remove]` — Mission Control's six session hooks (its dashboard sees the Claude sessions you start yourself; they talk only to 127.0.0.1), in every Claude config. Asks "Will this device run Mission Control?", default no, never on a work device. `agents` asks too when Mission Control is cloned (`$MC_DIR`, `~/Projects/mission-control` or `~/Projects/Personal/AIMissionControl/mission-control`), and refreshes the paths where the hooks already exist. The work is done by Mission Control's own `scripts/claude-hooks.sh install|remove|status` (exit 3 = not ready: packages, Node 26.7+ or a started hub missing; nothing changed); nothing is copied here. The installer passes `CLAUDE_CONFIG_DIR` per config and `MC_NODE` (the newest approved Node 26.7+). Needs jq. With several hubs, set `MC_GUILD`. Test: section 4 of `tests/installer/deploy-test.zsh`.
- `aiorca` — AIOrca / ACN has no hooks; it needs only deny rules so Claude never reads or edits `~/.acn` keys, tokens and state. They're read from AIOrca's own `skills/settings-snippet.json` (no copy) and merged into `permissions.deny` of every Claude config. `agents` asks when AIOrca is cloned (`$AIORCA_DIR`, `~/Projects/Personal/AIOrca`, `~/Projects/AIOrca`). Test: section 5.
- Project folders differ per device: both verbs take `--dir <folder>`, or set `MC_DIR` / `AIORCA_DIR` in `~/.zshrc.local`. The (unrelated) Orca app's hook on 15 events in `~/.claude/settings.json` (`~/.orca/agent-hooks/`) is not managed here. **Agents can't run it:** the blocklist stops agents running `install_copy.sh deploy/sync/agents/identity/backup restore`, toolshelf's `install.sh --register`, `claude mcp add/remove`, `claude config set` and `codex mcp add/remove`. Those commands write agent configs without the file paths showing in the command, so the path rules can't catch them. Agents edit the repo and print the command for the user to run. The hook also reads `~/.config/agents/host-rules.txt`, rules for the agent's own shell only (toolshelf `run` doesn't read it). It blocks `python`/`python3` (a project's `.venv/bin/python` is fine), `sed -i`/`perl -i`, and direct `node`/`npm`/`pnpm`/`java`/`mvn`/`gradle`/`go`/`cargo`. Edits go through the Edit tool and toolchains through `run`. Docker commands that change things (run, build, exec, rm, compose up …) ask the user, even in auto mode. Why: a 2026-11-28 check found ~1,700 such commands, almost all approved by auto mode (`Docs/AgentComponents.md`, "Host rules"). `AGENT_HOST_RULES=off` (in `~/.zshrc.local` or the Claude settings `env`) turns them off on a full-access machine; `blocklist.txt` still applies. Hook tests: `AGENT_HOST_RULES=off TOOLSHELF_BLOCKLIST=DotFiles/config/agents/blocklist.txt perl tests/agents/guard-test.pl DotFiles/config/agents/guard.sh tests/agents/guard-cases.txt` and, with `TOOLSHELF_HOST_RULES=DotFiles/config/agents/host-rules.txt` instead of the `off`, `… tests/agents/host-cases.txt`. Installer tests: `zsh -f tests/installer/deploy-test.zsh` runs `deploy` and `agents` in small fake homes. The script uses `set -e`, so a function must never end on a false `[ … ] && cmd`: use `if`, and end with `return 0`. That pattern once stopped deploy silently after the backup. `AGENTS.md` is the single source of the agent rules (toolshelf also sends it to every MCP client). Write it in ASD-STE100 style and keep it under 1600 bytes; check with `perl tests/agents/agents-md-test.pl`.

`~/.config/secrets/` is excluded from all three.

## When Creating Projects

- If the project needs specific tool versions, create a `.toolsrc` file.
- Java projects: JDK 11/17/25/26, Maven, Gradle, Ant available (see `components_check`). Gradle toolchains are limited to approved JDKs (`jdk_gradle_sync`); never enable auto-provisioning.
- Rust projects: `use_rust` (standalone toolchain, no rustup).
- Python projects: use `use_python`; user manages venvs directly (no wrapper).
- Node projects: use `use_node` (component-based; there is no nvm).
- Proxy: corporate zero-trust proxy is active by default (`http://127.0.0.1:3128`).
