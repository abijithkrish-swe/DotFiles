# -----------------------------------------------------------------------------
# 10-env.zsh — base environment & path, cache & state locations (XDG-ish)
# -----------------------------------------------------------------------------
# This centralizes all the “dotty” runtime files so $HOME stays clean.
# After adding this, you can remove your previous 50-history.zsh and
# 80-completions.zsh (we set variables here and let oh-my-zsh run compinit).
# -----------------------------------------------------------------------------

export EDITOR="vim"
export LANG="en_US.UTF-8"
export LC_ALL="en_US.UTF-8"
# Linux: en_US.UTF-8 exists only once generated (Debian: locales package +
# locale-gen); without it perl, git and others warn on every run. C.UTF-8 is
# always there. A minimal Debian has vi (vim-tiny), not vim.
if [[ $OSTYPE != darwin* ]]; then
  if ! locale -a 2>/dev/null | grep -qiE '^en_US\.utf-?8$'; then
    export LANG="C.UTF-8" LC_ALL="C.UTF-8"
  fi
  (( $+commands[vim] )) || EDITOR="vi"
fi
[[ -n ${DOTFILES_DEVICE[editor]} ]] && EDITOR=${DOTFILES_DEVICE[editor]}   # setup's answer

# Enable vi-style keybindings in Zsh
if [[ ${DOTFILES_DEVICE[keys]} == emacs ]]; then bindkey -e; else bindkey -v; fi
export KEYTIMEOUT=1  # faster ESC response (optional)

# Build PATH: Homebrew > System > Misc   (typeset -U path deduplicates)
path=(/usr/local/bin /usr/bin /bin /usr/sbin /sbin $path)

if [ -d "/opt/homebrew/bin" ]; then
  path=(/opt/homebrew/bin /opt/homebrew/sbin $path)
fi

# Low-priority additions (appended)
# Mysql client (if installed)
if [ -d "/usr/local/mysql/bin" ]; then
  path+=(/usr/local/mysql/bin)
fi

# --- XDG Base Directory ------------------------------------------------------
export XDG_CONFIG_HOME="$HOME/.config"
export XDG_DATA_HOME="$HOME/.local/share"
export XDG_CACHE_HOME="$HOME/.cache"
export XDG_STATE_HOME="$HOME/.local/state"

# --- Build-tool caches & data (XDG instead of ~/.gradle, ~/.npm, ~/.cargo, ~/go)
# These caches are shared safely across tool versions. GUI apps (IntelliJ,
# Android Studio) don't read zsh: set their "Gradle user home" to the same path.
# Maven stays at ~/.m2 (other tools, e.g. VS Code's LemMinX, write there anyway).
# AI-agent sandbox runs use their own caches under $XDG_CACHE_HOME/toolshelf/.
# setup's tool_caches=default leaves them where each tool puts them.
if [[ ${DOTFILES_DEVICE[tool_caches]} != default ]]; then
  export GRADLE_USER_HOME="$XDG_DATA_HOME/gradle"
  export npm_config_cache="$XDG_CACHE_HOME/npm"
  export NPM_CONFIG_USERCONFIG="$XDG_CONFIG_HOME/npm/npmrc"
  export CARGO_HOME="$XDG_DATA_HOME/cargo"
  export GOPATH="$XDG_DATA_HOME/go"
fi
# Binaries from `cargo install` / `go install` (low priority, appended)
[ -d "${CARGO_HOME:-$HOME/.cargo}/bin" ] && path+=("${CARGO_HOME:-$HOME/.cargo}/bin")
[ -d "${GOPATH:-$HOME/go}/bin" ] && path+=("${GOPATH:-$HOME/go}/bin")

# User-local binaries (claude, agy = Antigravity CLI, copilot, junie, etc.).
# Appended, so they never shadow Components or Homebrew. Installers like
# Antigravity's add `export PATH="$HOME/.local/bin:$PATH"` to ~/.zshrc: not
# needed here, and deploy's [m] moves such lines to ~/.zshrc.local.
if [ -d "$HOME/.local/bin" ] && ls "$HOME/.local/bin"/* &>/dev/null; then
  path+=($HOME/.local/bin)

  # Personal Claude config alias
  if [ -f "$HOME/.local/bin/claude" ] && [ -d "$XDG_CONFIG_HOME/claude-personal" ]; then
    alias myclaude='CLAUDE_CONFIG_DIR=$XDG_CONFIG_HOME/claude-personal claude'
  fi
fi

# Codex CLI: `codex` is a function in 69-toolshelf-mode.zsh. It runs the codex
# on PATH, or the copy inside the ChatGPT app (updates with the app, nothing to
# install), and adds one-off approval settings while guide mode is on. It
# shares ~/.codex/config.toml with the app: toolshelf MCP, approvals, [otel]
# and trusted projects apply to both.

# Main cache dir for Zsh-related state
export ZSH_CACHE_DIR="$HOME/.zshcache"
mkdir -p "$ZSH_CACHE_DIR"

# --- Zsh history (state) -----------------------------------------------------
# Larger history & single location
# We determine the filename here, but options are set later (in 50-history.zsh)
# to avoid conflicts with Oh-My-Zsh.

local _hist_name="zsh_history"

if [[ "$TERM_PROGRAM" == "vscode" ]]; then
  _hist_name="zsh_history_vscode"
elif [[ "$TERMINAL_EMULATOR" == "JetBrains"* || -n "$INTELLIJ_IDEA_CONSOLE" ]]; then
  _hist_name="zsh_history_jetbrains"
elif [[ -n "$ECLIPSE_CONSOLE" || -n "$ECLIPSE_HOME" ]]; then
  _hist_name="zsh_history_eclipse"
fi

export HISTFILE="$ZSH_CACHE_DIR/$_hist_name"
export HISTSIZE=${DOTFILES_DEVICE[history_size]:-200000}
export SAVEHIST=$HISTSIZE

# --- Completions dump (cache) -----------------------------------------------
# Move .zcompdump out of $HOME and let OMZ use it.
export ZSH_COMPDUMP="$ZSH_CACHE_DIR/.zcompdump"

# NOTE: oh-my-zsh will autoload+run compinit for you using $ZSH_COMPDUMP.
# If you ever disable OMZ’s completion layer, uncomment the two lines below:
# autoload -Uz compinit
# compinit -C

# --- Less history (state) ----------------------------------------------------
export LESSHISTFILE="$ZSH_CACHE_DIR/lesshst"

# --- MySQL history (state) ---------------------------------------------------
export MYSQL_HISTFILE="$ZSH_CACHE_DIR/mysql_history"

# --- Oh-My-Zsh sessions (if plugin enabled) ---------------------------------
export ZSH_SESSION_DIR="$ZSH_CACHE_DIR/sessions"
mkdir -p "$ZSH_SESSION_DIR"

# --- zoxide DB (data) --------------------------------------------------------
# Keep zoxide’s database under our cache dir instead of ~/.local/share/zoxide
export _ZO_DATA_DIR="$ZSH_CACHE_DIR/zoxide"
mkdir -p "$_ZO_DATA_DIR"

# --- (Optional) FZF tunables (uncomment if you want to keep fzf state here) --
# export FZF_DEFAULT_COMMAND='rg --files --hidden --follow --glob "!.git"'
# export FZF_CTRL_R_OPTS="--sort --exact"
# export FZF_TMUX=1
# export FZF_TMUX_HEIGHT="70%"

# ---------------------------------------------------------------------
# 20) OH-MY-ZSH (Core)
# ---------------------------------------------------------------------
