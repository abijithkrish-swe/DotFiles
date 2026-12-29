# Per-device files

`DotFiles/hosts/<device>/` holds what one device needs differently. The
installer uses it when that device's profile is active (today only `lab-asus`,
on Linux: host `lab-asus` + user `ak`, or `DOTFILES_PROFILE=<device>`).

- `config/<app>/<file>` replaces the shared `DotFiles/config/<app>/<file>` at
  deploy. Files without a copy here come from the shared folder. The drift
  review (`deploy`, `sync`) folds home edits back to the file they came from.
- `skip-config`: names under `DotFiles/config/` that aren't deployed there,
  one per line, `#` for comments.

Shell settings for a device stay in `DotFiles/zsh.d/profile/<device>.zsh`, and
the shell modules it doesn't load are listed in `zsh.d/05-platform.zsh`.
