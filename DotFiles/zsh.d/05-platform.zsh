# 05) platform: which OS this shell runs on, and the few names that differ.
#
# macOS is the main platform; Linux is tested on Debian 13 (tests/linux/).
# On macOS every value below is what the modules
# used before, so nothing changes there.
#
#   DOTFILES_OS       macos | linux
#   DOTFILES_DEVICE   this device's answers from `install_copy.sh setup`
#                     (~/.config/dotfiles/device.zsh, written by deploy); empty
#                     when setup never ran, and then every default is as before
#   DOTFILES_PROFILE  a profile in ~/.zsh.d/profile/<name>.zsh, loaded by
#                     98-profile.zsh (setup's low_memory=on: low-memory)
#   DOTFILES_SKIP     modules ~/.zshrc doesn't load: the wrong OS, or switched off
#   DOT_BAT / DOT_FD  (42-bat, 43-fd) the bat and fd command names (Debian:
#                     batcat, fdfind), empty when not installed. Use these in
#                     strings that another shell runs (MANPAGER, fzf commands).

typeset -gA DOTFILES_DEVICE=()
typeset -ga DOTFILES_DEVICE_SKIP=()
[[ -r $HOME/.config/dotfiles/device.zsh ]] && source "$HOME/.config/dotfiles/device.zsh"

if [[ $OSTYPE == darwin* ]]; then
  export DOTFILES_OS=macos
  typeset -ga DOTFILES_SKIP=()
else
  export DOTFILES_OS=linux
  # Mac-only: Colima, SigNoz on Colima and OpenObserve (launchd), Xcode
  # settings, Homebrew-linked components, CocoaPods.
  typeset -ga DOTFILES_SKIP=(63-colima.zsh 64-observability.zsh 64-openobserve.zsh
    66-xcode.zsh 70-components-brew.zsh 78-cocoapods.zsh)
fi
DOTFILES_SKIP+=($DOTFILES_DEVICE_SKIP)

# DOT_BAT / DOT_FD are set by 42-bat.zsh and 43-fd.zsh: PATH (Homebrew) is
# only complete after 10-env-path.zsh.
# Modules are also sourced alone (tests), so a module that needs BSD-vs-GNU
# date/stat checks $OSTYPE itself instead of relying on this file.
