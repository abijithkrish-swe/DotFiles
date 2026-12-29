# Linux support (Debian 13) — branch `feature/linux-support`

Status: **tested in a container and, in throwaway homes, on lab-asus itself**
(Debian 13 "trixie", 4 GB RAM, user `ak`; a headless device reached over SSH).
Not merged into `main`, and not yet deployed to a real home.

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
| git: editor, proxy, credentials | `config.macos`: `/usr/bin/vim`, proxy `127.0.0.1:3128`, `osxkeychain` | `config.linux`: no editor (uses `$EDITOR`), **no proxy**, `cache --timeout=28800` (in memory, 8 h); lab-asus keeps tokens in a file (below) |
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

## Per-device files (`DotFiles/hosts/lab-asus/`)

Decided with the user on 2026-12-30. Files here replace the shared ones at
deploy (`DotFiles/hosts/README.md`); the shared files and macOS don't change.

- **Approved versions:** its own `components.conf`, Linux x64 builds under
  `~/Components` as on the other devices. Only Node 26.7.0 (default,
  autoload); no Java or MySQL for now.
- **Not deployed:** signoz, openobserve, dashboards, cursor (`skip-config`).
  `69-toolshelf-mode` and `70-components-dockrun` aren't loaded either.
- **git tokens:** `store --file ~/.config/secrets/git-credentials`, because
  agents pull and push while nobody is there. No `gh`. Use one fine-grained
  token per repo, only the permissions it needs, with an expiry date; git asks
  once per repo (`useHttpPath`) and keeps it in a 600 file. Never put a token
  in a remote URL: it would be saved in `.git/config`.

### Agents on lab-asus

No toolshelf, so agents run tools directly, under these rules:

| | What |
|---|---|
| Runs | `node`, `npm ci`, `python3`, builds, `pip` in a venv, `git pull`, pushes to feature branches |
| Asks the user | installs into `~/Components` or `~/.local/bin`, changes to the approved list, global installs (`npm -g`, `cargo install`, `npx -y` …), version managers, **every push to `main`/`master`** (an approved merge) |
| Blocked | `sudo`, `apt`, `curl … \| sh`, `~/.ssh`, `~/.gnupg`, `~/.config/secrets`, `~/.config/gh`, `.env` files, Claude's login file, `git credential fill`, force pushes, deleting remote branches, changing these rules |

`guard.sh` enforces `blocklist.txt` (blocks) and `host-rules.txt` (asks);
`claude-push-guard.pl` checks pushes, because only code can know that a plain
`git push` on `main` pushes `main`. `settings.json` denies the same secret
paths to Claude's Read and Edit tools. Claude's telemetry isn't turned on.

**What this doesn't stop:** a script an agent runs (a test, an npm postinstall)
can read any file the user can, the git tokens included. So keep no private
SSH key here without a passphrase, and limit each token to one repo. The real
barrier is a separate Linux user for agents, not set up. Protect `main` on
GitHub too where the plan allows it.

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
3. Node, checked against the sha256 in the device's `components.conf`:
   ```
   cd ~/Components/Node && sha256sum node-v26.7.0-linux-x64.tar.xz
   mkdir 26.7.0 && tar xf node-v26.7.0-linux-x64.tar.xz -C 26.7.0 --strip-components=1
   ```
4. `sh install_copy.sh deploy`. At the drift review, answer `n` (discard) for
   `~/.zshrc`: it's oh-my-zsh's template, not something to fold into the repo.
   Then set the git identity, and say yes to the agent guardrails.
5. Open a new shell: `echo $DOTFILES_OS $DOTFILES_PROFILE; node -v` prints
   `linux lab-asus` and `v26.7.0`. Restart Claude Code.

The installer **does not install anything**. It copies config files and
reports which tools it found. Each shell module checks for its own tool and
quietly switches itself off when the tool is missing.

## Open items for the lab (not done here)

- **SSH.** Reach the device over Tailscale, with a login key and password login
  off. Test the Tailscale connection in a second session before closing
  anything.
- **Desktop.** It still boots into Xfce; `sudo systemctl set-default
  multi-user.target` frees that memory from the next boot.
- **Choosing features per device.** The installer could ask which parts a new
  device needs and write its `hosts/<device>/` folder. Later.
- **No ACN / AIOrca, no Mission Control** on lab-asus. Answer "no" if
  `agents` offers them; it only does when they're cloned.
- **Always-on laptop.** Done on lab-asus: `HandleLidSwitch=ignore` in logind,
  and the sleep and suspend targets are masked. System config, not part of
  these dotfiles.
- **Ubuntu test machine with Docker.** Add its checks to
  `tests/linux/debian-test.sh` (an Ubuntu image), then widen the installer's
  guard. Until then, use `DOTFILES_ALLOW_LINUX=1`.

## Test results (2026-12-30, on lab-asus)

`sh tests/linux/host-test.sh` (no Docker; working tree → throwaway home):

| Part | Result |
|---|---|
| the container checks below, run on the device with oh-my-zsh, starship, zoxide | 37/37 |
| device files: Node at login, skipped configs, vault and token file modes, one token per repo, drift, backups | 16/16 |
| guard: installs, secrets, rules (`tests/agents/lab-guard-cases.txt`) | 68/68 |
| guard: pushes (`tests/agents/push-cases.txt`) | 46/46 |

`toolshelf-mode-test` fails 7 of 33 on Linux (it and the module use BSD
`date -r <epoch>` and `sed -i ''`). The module isn't loaded on lab-asus; fix it
before a Linux device uses toolshelf.

Not tested: the hooks in a live Claude Code session on this device, and macOS
itself since the per-device files. Before merging, run on the Mac:
`zsh -f tests/linux/macos-parity.zsh` and `zsh -f tests/installer/deploy-test.zsh`.

## Test results (2026-12-30, from the Mac, before the per-device files)

| Test | Result |
|---|---|
| `sh tests/linux/debian-test.sh` — deploy into a fresh Debian 13 home (container: host lab-asus, user ak, 4 GB), login shell, settings, agents merge | **37/37 pass**; login shell quiet, ~30 ms (no oh-my-zsh in the box) |
| same script — guard on a box that says Ubuntu | refuses with nothing written; `DOTFILES_ALLOW_LINUX=1` deploys with a warning; no profile on another host |
| same script with `main` (baseline, no Linux support) | JDK/MySQL notes at every login, no bat/fd, git proxy `127.0.0.1:3128` + `osxkeychain` + missing `/usr/bin/vim`, tmux `pbcopy`, Docker config with keychain/Colima |
| `zsh -f tests/linux/macos-parity.zsh` — login shell from `main` vs branch on macOS, 484 aliases/functions/options/env lines | identical except the new `DOTFILES_*`/`DOT_*` variables and 2 helper functions; startup the same (~270 ms) |
| `zsh -f tests/installer/deploy-test.zsh` (macOS fake homes) | 48 pass; the 4 fold-warning failures also fail on `main`. New checks: git still resolves proxy, `osxkeychain`, `/usr/bin/vim` and identity; docker/colima configs still deployed; `zsh -i` quiet |
| toolshelf-mode, claude-statusline, components parity, wrapper-return, devhelp coverage | same as `main`: 33/33, 11/11, 24/24, 18/18, ok |
| android-ndk, guard cases | same counts as `main` (12/13, 42/124); the failures are older and environmental |

Not tested: a desktop session (wl-copy/xclip), and Java or Python builds.

The test image: `docker build -t dotfiles-debian13-test tests/linux`
(Debian 13 + zsh, git, perl, python3, rsync, jq, curl, vim-tiny, tmux, bat,
fd-find, user `ak`).
