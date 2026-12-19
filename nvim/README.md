# Neovim Configuration

A modular Neovim configuration with support for GUI and terminal environments.

## Features

- Cross-platform on macOS, FreeBSD, Linux, and Windows (MSYS2)
- Modular design with clean separation of concerns
- Automatic GUI detection with enhanced features
- Language server integration via `mise` and native `vim.lsp.config`/`vim.lsp.enable`
- Native Tree-sitter highlighting with `tree-sitter-manager.nvim` and `mini.ai`
- Configurable color modes for different environments

## Installation

Run the unified top-level installer from the repository root:

```sh
# Links dotfiles, installs/upgrades mise tools (CLI tools, LSP servers, linters, tree-sitter CLI),
# syncs Lazy plugins and Tree-sitter parsers
../install.sh
```

## Commands

- `:TerminalMode` - Switch to basic ANSI colors
- `:GUIMode` - Switch to GUI mode with true colors
- `:ColorAnalyze` - Analyze color scheme information
- `:Diagnostics` - Show terminal and system diagnostics
- `:TSManager` - Manage Tree-sitter parsers

## Development

```sh
# Lint Lua files in nvim/ (or run `make lint` at repo root to lint everything)
make lint
```
