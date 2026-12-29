# 42) bat (pretty cat) — optional
# https://github.com/sharkdp/bat
# Install: brew install bat   (Debian: apt install bat → the command is batcat)

# Debian installs it as batcat: the alias covers typing, DOT_BAT the commands
# other programs run (MANPAGER here, fzf's preview in 44-fzf.zsh).
if (( $+commands[bat] )); then DOT_BAT=bat
elif (( $+commands[batcat] )); then DOT_BAT=batcat; alias bat=batcat
else DOT_BAT=; fi
_bat=$DOT_BAT
if [[ -n $_bat ]]; then
  export BAT_THEME="TwoDark"

  # 1. Use bat as a colorizing pager for man pages (sh can't see aliases)
  export MANPAGER="sh -c 'col -bx | $_bat -l man -p'"
  
  # 2. Safety alias: prevent accidental large file prints? 
  # (User choice, but 'cat' -> 'bat' allows paging automatically)
  alias cat='bat -p' 
  
  # 3. Explicit aliases
  alias batp='bat --style=plain'        # Plain text (copy-paste friendly)
  alias batn='bat --style=numbers'      # Numbers only
  alias batt='bat --style=numbers,changes' # Track git changes
  
  # 4. Help integration: Highlight help output
  # Usage: git commit --help
  alias -g -- --help="--help 2>&1 | $_bat --language=help --style=plain"

fi
unset _bat
