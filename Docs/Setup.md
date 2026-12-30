# Setting up a device

The same repo works for different machines and people: a Mac, a Linux box, WSL
in Windows, or a friend's clone. The repo holds the **choices**; each device
keeps its own **answers**.

```sh
git clone https://github.com/abijithkrish-swe/DotFiles.git ~/dotfiles   # any folder
cd ~/dotfiles && sh install_copy.sh setup
```

Needed first: `git` and `zsh`. On Windows, install WSL and do this inside it, in
your Linux home folder (not under `/mnt/c`).

## What the wizard does

1. **Looks at the machine:** system, processor, memory, package manager.
2. **Asks to check what's installed:** tools on PATH, your tool folders, agent
   apps. It lists what's required, found and missing, with the install command.
   It installs nothing itself.
3. **Asks the main questions:** tool versions and their folder, AI agent rules,
   where git keeps tokens, a proxy.
4. **Shows the whole plan.** Type a number to change a line, Enter to accept,
   `q` to leave without writing anything.
5. **Saves and deploys.** Files it replaces are backed up in `Backup/<time>/`.

Answers are in `~/.config/dotfiles/device.conf` (plain `key=value`). Run `setup`
again to change them; `setup --show` prints them, `setup --defaults` takes every
suggestion without asking. Anything not covered goes in `~/.zshrc.local`, which
is yours.

## What you can choose

**Parts, on or off** (`DotFiles/setup/features.conf`): prompt, oh-my-zsh, modern
tools (eza, bat, fd), navigation, fzf, tmux, vim, git config, aliases, extra
aliases (there `push` is a **force push**, so it's off for a new device), vault,
components, dockrun, Antigravity; on a Mac also Colima, Xcode and observability.

| Setting | Values |
|---|---|
| `components_dir` | where tool versions are unpacked (`~/Components`, or any folder) |
| `components_list` | `own`: approved versions kept on this device. `shared`: the repo's list (Mac only, Apple silicon builds) |
| `tool_caches` | `xdg` (`~/.cache`, `~/.local/share`) or `default` (`~/.gradle`, `~/.npm`, `~/.cargo`, `~/go`) |
| `history_size`, `history_shared` | a number; `on`/`off` |
| `keys`, `editor` | `vi`/`emacs`; any command |
| `low_memory` | smaller builds, suggested under 6 GB (`zsh.d/profile/low-memory.zsh`) |
| `agents`, `agent_push` | below |
| `git_login` | `keychain` (Mac), `windows` (WSL), `memory` (8 hours), `file`, `none` |
| `git_proxy` | `none` or a URL |

Config files that programs look for in `~/.config` (git, tmux, starship) stay
there whatever `tool_caches` says.

**Tool versions.** With an `own` list, setup looks through the folder, offers the
versions it finds, and prints the unpack command for archives it finds. Later:
unpack a new version, then run `setup` again or add its line to
`~/.config/components/components.conf`.

**git tokens in a file** (`git_login=file`) suit a machine where agents pull and
push while nobody is there. They're in `~/.config/secrets/git-credentials`, plain
text that only your user can read, one per repo. Use fine-grained tokens limited
to one repo, with an expiry date, and never put one in a remote URL.

## Agent rules

| `agents=` | |
|---|---|
| `direct` | agents run your tools themselves, under the rules below (`DotFiles/setup/agents-direct/`) |
| `toolshelf` | agents get tools only through the toolshelf MCP server, a separate install (`Docs/AgentComponents.md`) |
| `none` | nothing is added to any agent; what an earlier choice added is taken out |

With `direct`:

- **Runs:** `node`, `npm ci`, `python3`, builds, `pip` in a venv, `git pull`,
  pushes to feature branches.
- **Asks you:** installs into the tool folder or `~/.local/bin`, changes to the
  approved list, global installs (`npm -g`, `cargo install`, `npx -y`, `brew`),
  and, with `agent_push=guarded`, **every push to `main` or `master`**.
- **Blocked:** `sudo`, `apt`, `curl … | sh`, `~/.ssh`, `~/.gnupg`, token files,
  `.env` files, changing these rules; with `agent_push=guarded` also force pushes
  and deleting remote branches.

`guard.sh` reads `blocklist.txt` (blocks) and `host-rules.txt` (asks);
`claude-push-guard.pl` checks pushes, because only code can know that a plain
`git push` on `main` pushes `main`. Claude Code runs them as hooks.

**Grok, Antigravity and Codex** get the same guard and rules when they're installed
(run `install_copy.sh agents` after installing one). `agent-guard.pl` runs
before every tool call, passes commands to the guards above, and checks file
tools against the `Read(…)` and `Edit(…)` rules in `claude-settings.json`. If it
can't run, the tool call is refused.

| | Grok | Antigravity | Codex |
|---|---|---|---|
| Hook | `~/.grok/hooks/dotfiles-guard.json` | `dotfiles-guard` in `~/.gemini/config/hooks.json` | the `agent-guard.pl` entry in `~/.codex/hooks.json` |
| Rules | `~/.grok/rules/dotfiles.md` | `~/.gemini/config/rules/dotfiles.md` | `~/.codex/AGENTS.md` |
| What "asks you" does | asks; a headless run stops | refuses, and tells you to run it: with its approvals off, Antigravity skips the question | refuses, and tells you to run it: a Codex hook can't ask |

**Codex needs one more step: trust the guard.** Open `codex`, type `/hooks` and
trust it. Until then Codex skips the guard, and `codex exec` doesn't even warn.
`install_copy.sh agents` asks Codex and says whether the guard is on; if a new
version of these dotfiles changes the hook line, you have to trust it again.
Codex doesn't show hooks what is typed into a command that is already running,
so the guard refuses to open a bare shell (`bash`, `zsh -i`).

After updating one of these CLIs, run `sh tests/agents/live-guard-test.sh`: it checks
the guard inside the real CLIs with a fake model, without your accounts.

**What the rules can't stop:** a script an agent runs (a test, an npm
postinstall) can read any file you can. Give SSH keys a passphrase, limit each
token to one repo, and protect `main` on GitHub. The real barrier is a separate
user account for agents.

## Agent CLIs on a new device

Do these yourself, in this order (agents may not). Skip the CLIs you don't want.

1. **Install.** Each command runs the maker's own installer:

   | CLI | Install |
   |---|---|
   | Claude Code | `curl -fsSL https://claude.ai/install.sh \| bash` |
   | Codex | `curl -fsSL https://chatgpt.com/codex/install.sh \| sh` |
   | Grok | `curl -fsSL https://x.ai/cli/install.sh \| bash` |
   | Antigravity | `curl -fsSL https://antigravity.google/cli/install.sh \| bash` |

   An installer may add lines to `~/.zshrc`; the next `deploy` offers to move
   them to `~/.zshrc.local`.
2. **Give them the rules and guards:** `sh install_copy.sh setup` on a new
   device, or `sh install_copy.sh agents` if it's already set up. Choose
   `agents=direct`: with `toolshelf`, Grok, Antigravity and Codex get no guard.
3. **Sign in.** Over SSH, use the last column and open the link on any device:

   | CLI | With a browser | Over SSH |
   |---|---|---|
   | Claude Code | `claude`, then `/login` | the same |
   | Codex | `codex login` | `codex login --device-auth` |
   | Grok | `grok login` | `grok login --device-auth` |
   | Antigravity | `agy login` | `agy login --no-browser` |

4. **Codex only: trust the guard.** Open `codex`, type `/hooks` and trust the
   `agent-guard.pl codex` hook.
5. **Check:** `sh install_copy.sh agents` must say `trusted in Codex: the guard
   is on`. With node installed, `sh tests/agents/live-guard-test.sh` tests the
   guard in Grok, Antigravity and Codex.
6. Restart agent sessions that were already open.

## A Mac that never ran setup

It keeps working as before setup existed: `deploy` installs everything, with the
repo's own component list and toolshelf rules. Run `setup` there when you want
to choose.

## Adding an optional part

Add a line to `DotFiles/setup/features.conf`: key, platform, the zsh modules and
the files it owns, one sentence. If "on" isn't a good suggestion, add a case to
`w_suggest` in `DotFiles/setup/wizard.sh`. Then run
`sh tests/setup/setup-test.sh`: it switches every part off in turn.
