# 78) Neovim
# Versions come from the components manifest: ~/Components/Neovim/<version>
# links to Homebrew's build (/opt/homebrew/Cellar/neovim/<ver>). Keep it pinned
# (brew pin neovim) so an upgrade can't remove the folder the link points to.
neovim_list() { components_list neovim Neovim; }

use_neovim() {
  if [[ "$1" == "off" ]]; then neovim_clear; return; fi
  components_activate neovim Neovim _NEOVIM_ACTIVE_BIN "$1" || return 1
  echo "Switched to Neovim $CM_V"; nvim --version 2>/dev/null | head -1
  return 0   # activation decides the result, not the version check (toolup counts failures)
}

neovim_clear() { components_deactivate neovim Neovim _NEOVIM_ACTIVE_BIN; echo "Neovim removed"; }
alias neovim_use='use_neovim'
alias neovim_off='neovim_clear'

load_components_completion "use_neovim" "neovim"
