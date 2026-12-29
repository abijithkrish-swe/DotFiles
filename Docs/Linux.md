# Linux support (Debian 13) — branch `feature/linux-support`

Status: **built and tested in a container, not yet run on real hardware.**
Branch only: not merged into `main`, not deployed anywhere. The first real
target is **lab-asus** (Debian 13 "trixie", 4 GB RAM, user `ak`). Fixes found
there are made on this branch by the agent on that machine.

macOS stays the main platform, and nothing changes there (checked; see
"Test results").

## What is guarded

- **Installer** (`install_copy.sh`): every verb except `help` checks the OS
  first.
  - macOS: as before.
  - Debian 13: goes on and prints one line, e.g.
    `🐧 Debian GNU/Linux 13 (trixie) on lab-asus (user ak): Linux settings + the lab-asus profile (4 GB).`
  - Any other Linux (Ubuntu, Debian 12 …): stops before writing anything.
    `DOTFILES_ALLOW_LINUX=1 sh install_copy.sh deploy` goes on anyway, with a
    warning. Use this for the Ubuntu test machine until it has its own checks.
  - Anything else: stops.
- **Shell** (`~/.zsh.d/05-platform.zsh`): sets `DOTFILES_OS=macos|linux`. On
  Linux it lists the Mac-only modules in `DOTFILES_SKIP`, and `~/.zshrc`
  doesn't load them. On macOS the list is empty.
- **Host profile**: `DOTFILES_PROFILE=lab-asus` only when the host is
  `lab-asus` **and** the user is `ak`. `98-profile.zsh` then loads
  `~/.zsh.d/profile/lab-asus.zsh`. To pick a profile by hand, set
  `DOTFILES_PROFILE` in `~/.zshenv`.

## What differs on Linux

| Area | macOS (unchanged) | Linux |
|---|---|---|
| Modules not loaded | — | `63-colima`, `64-observability` (SigNoz), `64-openobserve` (launchd), `66-xcode`, `70-components-brew`, `78-cocoapods` |
| bat / fd | `bat`, `fd` | Debian's `batcat`, `fdfind`; aliased to `bat`/`fd`, and named directly where other programs run them (`MANPAGER`, fzf) |
| Locale | `en_US.UTF-8` | same when generated, else `C.UTF-8` (no perl/git locale warnings) |
| `EDITOR` | `vim` | `vim`, or `vi` on a minimal Debian (vim-tiny) |
| git: editor, proxy, credentials | `config.macos`: `/usr/bin/vim`, proxy `127.0.0.1:3128`, `osxkeychain` | `config.linux`: no editor (uses `$EDITOR`), **no proxy**, `cache --timeout=28800` (in memory, 8 h) |
| tmux copy | `pbcopy` | `wl-copy` or `xclip` when installed; over SSH, tmux's OSC 52 |
| Docker | `DOCKER_CONFIG=~/.config/docker` (keychain, Colima context) | default `~/.docker`; `~/.config/docker` and `~/.config/colima` are not deployed |
| Android SDK | `~/Library/Android/sdk` | `~/Android/Sdk` |
| Claude `agents` verb | + sound hooks (`afplay`) | no sound hooks; guard, folder hook and status line as on macOS |
| Login notes about Components | as before | none while `~/Components` doesn't exist |

**git** works through one include. `config` includes `~/.config/git/platform`,
which `deploy` and `sync` write. It holds one line that includes
`config.macos` or `config.linux`, and it sits before `identity` and `local`,
so those still win. A machine that needs a proxy or a keyring helper sets it
in `~/.config/git/local`.

**lab-asus profile** (4 GB): each value is used only when not already set.
- `GRADLE_OPTS="-Xmx256m -Dorg.gradle.jvmargs=-Xmx1g -Dorg.gradle.workers.max=2"`
- `MAVEN_OPTS="-Xmx1g"`
- `CARGO_BUILD_JOBS=2`, `GOFLAGS=-p=2`

Node's heap is not capped: a cap would also hit Claude Code and the other
agent CLIs.

## Setting up lab-asus

1. Packages. The deploy report lists what's missing, with the exact command:
   ```
   sudo apt install zsh git tmux bat fd-find fzf zoxide starship eza direnv jq curl python3 perl rsync vim
   ```
   Optional: `locales`, then `sudo dpkg-reconfigure locales` for en_US.UTF-8.
2. Clone the repo and check out the branch. On lab-asus it lives at
   `/home/ak/Projects/DotFiles` (on the Mac, `~/Projects/Personal/zshrc/configured`).
   Any folder works: the installer finds its own folder, and nothing deployed
   refers to the repo's path.
   ```
   git clone https://github.com/abijithkrish-swe/DotFiles.git ~/Projects/DotFiles
   cd ~/Projects/DotFiles && git switch feature/linux-support
   ```
   Commands in `CLAUDE.md` and the other docs say
   `~/Projects/Personal/zshrc/configured/...`; on lab-asus read that as
   `~/Projects/DotFiles/...`.
3. Deploy, then set the git identity when asked:
   `sh install_copy.sh deploy`
4. `chsh -s /usr/bin/zsh`, log in again, and check that `echo $DOTFILES_OS $DOTFILES_PROFILE` prints `linux lab-asus`.

The installer **does not install anything**. It copies config files and
reports which tools it found. Each shell module checks for its own tool and
quietly switches itself off when the tool is missing.

## Open items for the lab (not done here)

- **Java / Python / Node.** The components system (`use_jdk`, `toolup`,
  `~/Components`, the manifest) holds macOS builds. On lab-asus the plan is
  system-wide installs (apt or vendor packages), which work from `PATH` as
  is. `use_<tool>` and `components_check` will report those versions as
  missing; that's expected there. Linux builds in the manifest are a later
  change.
- **No toolshelf on lab-asus.** `AGENTS.md`, which `agents` imports into
  Claude's `CLAUDE.md`, tells agents to use the toolshelf MCP. Until that's
  adapted, either skip `install_copy.sh agents` on lab-asus, or let the lab
  agent make `AGENTS.md`'s toolshelf rules conditional. The guard hook itself
  works without toolshelf (checked in the container).
- **No ACN / AIOrca, no Mission Control** on lab-asus. Answer "no" if
  `agents` offers them; it only does when they're cloned.
- **Always-on laptop.** Suspend on lid close is a systemd-logind setting
  (`HandleLidSwitch=ignore` in `/etc/systemd/logind.conf`). It's system
  config, not part of these dotfiles.
- **Ubuntu test machine with Docker.** Add its checks to
  `tests/linux/debian-test.sh` (an Ubuntu image), then widen the installer's
  guard. Until then, use `DOTFILES_ALLOW_LINUX=1`.

## Test results (2026-12-30, from the Mac)

| Test | Result |
|---|---|
| `sh tests/linux/debian-test.sh` — deploy into a fresh Debian 13 home (container: host lab-asus, user ak, 4 GB), login shell, settings, agents merge | **37/37 pass**; login shell quiet, ~30 ms (no oh-my-zsh in the box) |
| same script — guard on a box that says Ubuntu | refuses with nothing written; `DOTFILES_ALLOW_LINUX=1` deploys with a warning; no profile on another host |
| same script with `main` (baseline, no Linux support) | JDK/MySQL notes at every login, no bat/fd, git proxy `127.0.0.1:3128` + `osxkeychain` + missing `/usr/bin/vim`, tmux `pbcopy`, Docker config with keychain/Colima |
| `zsh -f tests/linux/macos-parity.zsh` — login shell from `main` vs branch on macOS, 484 aliases/functions/options/env lines | identical except the new `DOTFILES_*`/`DOT_*` variables and 2 helper functions; startup the same (~270 ms) |
| `zsh -f tests/installer/deploy-test.zsh` (macOS fake homes) | 48 pass; the 4 fold-warning failures also fail on `main`. New checks: git still resolves proxy, `osxkeychain`, `/usr/bin/vim` and identity; docker/colima configs still deployed; `zsh -i` quiet |
| toolshelf-mode, claude-statusline, components parity, wrapper-return, devhelp coverage | same as `main`: 33/33, 11/11, 24/24, 18/18, ok |
| android-ndk, guard cases | same counts as `main` (12/13, 42/124); the failures are older and environmental |

Not tested: real hardware, systemd, a desktop session (wl-copy/xclip),
oh-my-zsh + starship + zoxide on Linux (not in the test image), and Java,
Python or Node builds.

The test image: `docker build -t dotfiles-debian13-test tests/linux`
(Debian 13 + zsh, git, perl, python3, rsync, jq, curl, vim-tiny, tmux, bat,
fd-find, user `ak`).
