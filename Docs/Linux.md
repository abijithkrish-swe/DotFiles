# Linux and WSL

macOS is the main platform. Linux is tested on **Debian 13**; other
distributions and WSL are expected to work, and `setup` says so. Branch
`feature/linux-support`, not merged into `main` yet.

Start with `sh install_copy.sh setup` (`Docs/Setup.md`). On Linux the other
verbs ask for it first. Nothing about a particular machine is in the repo.

## What differs on Linux

| Area | macOS | Linux |
|---|---|---|
| Modules not loaded | — | `63-colima`, `64-*` (observability), `66-xcode`, `70-components-brew`, `78-cocoapods` |
| bat / fd | `bat`, `fd` | Debian's `batcat`, `fdfind`, aliased to `bat`/`fd` and named directly where other programs run them |
| Locale | `en_US.UTF-8` | the same when generated, else `C.UTF-8` |
| git: editor, proxy, tokens | from `setup`; without it `config.macos` | from `setup`, written to `~/.config/git/platform` |
| tmux copy | `pbcopy` | `wl-copy`, `xclip`, or `clip.exe` in WSL; over SSH, tmux's OSC 52 |
| Docker | `~/.config/docker` with the Colima part | default `~/.docker` |
| Android SDK | `~/Library/Android/sdk` | `~/Android/Sdk` |
| Claude sound hooks | yes | no (`afplay`) |
| Component versions | shared or own list | own list: the repo's list holds Mac builds |

## Open items

- `69-toolshelf-mode` (guide mode) uses BSD `date -r <epoch>`: 7 of 33 of its
  tests fail on Linux. It loads only with `agents=toolshelf`; fix it before
  using toolshelf on Linux.
- WSL, Ubuntu, Fedora and Arch are untested on real machines. The dnf and
  pacman package names in `wizard.sh` are unverified.

## Tests

| Command | Where | What |
|---|---|---|
| `sh tests/setup/setup-test.sh` | Linux or Mac, no Docker | the wizard, each part on and off, agent rules, a simulated Mac |
| `sh tests/linux/debian-test.sh` | with Docker | a fresh Debian 13 home, and the same box as Ubuntu |
| `zsh -f tests/linux/macos-parity.zsh` | on a Mac | the login shell is the same as on `main` |
| `zsh -f tests/installer/deploy-test.zsh` | on a Mac | deploy without setup is as before |

Results on 2026-12-30: `setup-test.sh` passes on Debian 13. The Docker and Mac
tests haven't been run since setup was added; run them before merging.
