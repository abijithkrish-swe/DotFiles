# DotFiles

A modular **zsh + developer environment** setup that keeps `$HOME` clean, portable, and productive.

- 🧩 **Modular design** → config splits in `zsh.d/`.
- 🧹 **Clean home** → artifacts in `~/.zshcache`.
- ⚡ **Rule of 5** → Standardized `use`/`start`/`stop` for all tools.
- 🔐 **Vault** → Built-in encryption for local secrets.

## 📚 Documentation

- [**User Guide**](Docs/UserGuide.md): Core aliases, navigation, shell options.
- [**Components Guide**](Docs/Components.md): Managing JDK, Redis, MySQL, Python versions.
- [**Advanced**](Docs/Advanced.md): Toolup automation. | [**Secrets**](DotFiles/SECRETS.md): Vault System.
- [**Setup**](Docs/Setup.md): New device, what you can choose. | [**Linux & WSL**](Docs/Linux.md)
- [**Installation**](INSTALL.md): How to deploy.

## Quick Start

Works on macOS, Linux (tested on Debian 13) and Windows through WSL. Needs `git` and `zsh`.

1. Clone the repo, anywhere.
2. Run `sh install_copy.sh setup`. It looks at your machine, asks what you want, shows the plan and deploys.
   Your answers stay on your device; replaced files are backed up. See [Setup](Docs/Setup.md).
3. Restart zsh (`exec zsh`). Run `setup` again whenever you want to change something.

Already installed and edited things directly in `$HOME`? Use `./install_copy.sh sync`
to reconcile repo and home in either direction, one change at a time. Run
`./install_copy.sh help` for all verbs.
