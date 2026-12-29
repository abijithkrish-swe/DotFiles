# 98) host profile: ~/.zsh.d/profile/$DOTFILES_PROFILE.zsh, when one is set
# (05-platform.zsh picks it from host and user, e.g. lab-asus). Loaded late,
# so it sees everything above; ~/.zshrc.local (99) still wins.
if [[ -n ${DOTFILES_PROFILE:-} ]]; then
  if [[ -r $HOME/.zsh.d/profile/$DOTFILES_PROFILE.zsh ]]; then
    source "$HOME/.zsh.d/profile/$DOTFILES_PROFILE.zsh"
  else
    echo "Note: no profile ~/.zsh.d/profile/$DOTFILES_PROFILE.zsh (DOTFILES_PROFILE=$DOTFILES_PROFILE)"
  fi
fi
