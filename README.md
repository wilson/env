# Environment Config Files

Cross-platform "dotfiles", currently supports:
- FreeBSD
- macOS
- Linux
- Windows (MSYS2) — see [README.Windows.md](README.Windows.md)

## Installation

- Check out this repository into `~/.dotfiles`
- Execute `~/.dotfiles/install.sh` (or `make install`)

`install.sh` is an idempotent POSIX `sh` bootstrapper that:
- Links all top-level subdirectories to `${XDG_CONFIG_HOME:-~/.config}` (except `home`, whose contents link into `${HOME}` with a leading dot; `ssh`, where only `ssh/config` links into a real `0700` `~/.ssh` directory; and `scripts`, which holds opt-in platform-specific scripts; `zsh/.zshenv` is also linked to `~/.zshenv`)
- Installs minimal platform bootstrap packages (e.g. Homebrew formulae/casks on macOS, `pkg` on FreeBSD) and IBM Plex Mono
- Installs, upgrades, and prunes declarative CLI/dev tools, LSP servers, and linters via `mise/conf.d/*.toml` ([00-tools.toml](mise/conf.d/00-tools.toml), [10-neovim.toml](mise/conf.d/10-neovim.toml); per-machine `mise use --global` writes to gitignored `mise/config.toml`)
- Syncs Neovim plugins (`vim.pack`) and Tree-sitter parsers
- Refreshes cached zsh completions and precompiled zsh scripts
- Runs an optional `post_install.<Platform>.sh` hook if present and executable

Useful flags:
- `./install.sh -n` / `--dry-run` — preview planned actions without making changes
- `./install.sh --only <stages>` — run only specific stages (`links`, `packages`, `mise`, `fonts`, `neovim`, `zsh`)
- `./install.sh --skip <stages>` — skip specific stages (comma-separated or repeatable)

## Development

```sh
# Lint shell scripts, Lua configs, zsh scripts/functions, JSON, and TOML
make lint
```

-----
*© 02026 Wilson Bilkovich*
