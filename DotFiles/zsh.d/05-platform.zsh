# 05) platform: which OS this shell runs on, and the few names that differ.
#
# macOS is the main platform; Linux support is for Debian 13 (tested in
# tests/linux/debian-test.sh). On macOS every value below is what the modules
# used before, so nothing changes there.
#
#   DOTFILES_OS       macos | linux
#   DOTFILES_PROFILE  a host profile in ~/.zsh.d/profile/<name>.zsh, loaded by
#                     98-profile.zsh; set it in ~/.zshenv to choose one by hand
#   DOTFILES_SKIP     modules ~/.zshrc doesn't load on this OS
#   DOT_BAT / DOT_FD  (42-bat, 43-fd) the bat and fd command names (Debian:
#                     batcat, fdfind), empty when not installed. Use these in
#                     strings that another shell runs (MANPAGER, fzf commands).

if [[ $OSTYPE == darwin* ]]; then
  export DOTFILES_OS=macos
  typeset -ga DOTFILES_SKIP=()
else
  export DOTFILES_OS=linux
  # Mac-only: Colima, SigNoz on Colima and OpenObserve (launchd), Xcode
  # settings, Homebrew-linked components, CocoaPods.
  typeset -ga DOTFILES_SKIP=(63-colima.zsh 64-observability.zsh 64-openobserve.zsh
    66-xcode.zsh 70-components-brew.zsh 78-cocoapods.zsh)
  # lab-asus: Debian 13 home-lab laptop, 4 GB RAM, user ak
  # ($USERNAME is set by zsh itself; $USER can be missing, e.g. in containers)
  if [[ -z $DOTFILES_PROFILE && ${HOST%%.*} == lab-asus && $USERNAME == ak ]]; then
    export DOTFILES_PROFILE=lab-asus
  fi
  # No toolshelf and no Docker there: skip guide mode and dockrun too.
  if [[ $DOTFILES_PROFILE == lab-asus ]]; then
    DOTFILES_SKIP+=(69-toolshelf-mode.zsh 70-components-dockrun.zsh)
  fi
fi

# DOT_BAT / DOT_FD are set by 42-bat.zsh and 43-fd.zsh: PATH (Homebrew) is
# only complete after 10-env-path.zsh.
# Modules are also sourced alone (tests), so a module that needs BSD-vs-GNU
# date/stat checks $OSTYPE itself instead of relying on this file.
