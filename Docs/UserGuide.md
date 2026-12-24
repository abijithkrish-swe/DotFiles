# User Guide

## Overview
This configuration is designed for modularity, safety, and hygiene.
- **Zsh.d**: Configuration is split into numbered files in `~/.zsh.d/`.
- **Hygiene**: Runtime artifacts (history, swap files) are forced into `~/.zshcache/`.

## Core Aliases
### Navigation & Listing
- `..`, `...`: Move up directories.
- `ll`: List detailed (`ls -lah`).
- `la`: List all (`ls -A`).

### Git
- `gs`: Status short.
- `ga`: Add.
- `gcm`: Commit message.
- `undo`: Soft reset last commit (`HEAD~1`).
- `unpushed`: Show commits not yet pushed.
- `gl`: Graph log.

### System
- `please`: Rerun last command with sudo.
- `tm`: Tmux helper.

## tmux: sessions that survive a reboot
- `tm [name]` attaches or creates a session (default `main`); `tl` lists,
  `tk <name>` kills one, `tka` kills the server.
- `tmux-check` says whether the running server matches `tmux.conf`.

**Save before a reboot or update:** `tmux-snapshot`. It writes a restore
script with every session, window name and folder, plus the Claude
conversation in each window (any config, e.g. `myclaude`). It keeps the
newest 5 (`TMUX_SNAPSHOT_KEEP`); `tmux-snapshot list` shows them.

**Restore after the reboot:**
```
zsh ~/.local/state/tmux-snapshots/latest.zsh
```
- Only sessions that aren't running are created.
- Each window that had Claude gets `claude --resume <id>` typed in but **not
  started**, and the restore lists those windows. Press Enter in a window to
  resume it. An idle Claude session still takes ~110 MB, so start only the ones
  you need today.
- `zsh …/latest.zsh --start` starts them all at once.
- A window with several panes is saved as its first pane only.

**On a new machine (Mac or Linux):** deploy with `install_copy.sh deploy`;
the tools land in `~/.config/tmux/bin`, which `46-tmux.zsh` puts on PATH.
Snapshots are per machine (`~/.local/state/tmux-snapshots/`): copy one over
only if the same folders and Claude conversations exist there. On Linux,
copy mode uses `pbcopy` for the clipboard, which Linux doesn't have: change
`copy-command` in `tmux.conf` to `wl-copy` (Wayland) or `xclip -selection
clipboard` (X11).

## Help System
Run `devhelp` to see a cheatsheet of available commands.
