# Pending

Nothing currently!

# Complete

## `vim.pack` Migration

Replaced `folke/lazy.nvim` with Neovim 0.13's built-in `vim.pack`:
- Managed plugins declaratively via `vim.pack.add()` in `custom/packages.lua`, storing installs under `${XDG_DATA_HOME}/nvim/site/pack/core/opt` and tracking revisions in `nvim/nvim-pack-lock.json`.
- Replaced Lazy's `ft` / `lazy = true` hooks with native `FileType` (`render-markdown.nvim`) and `ColorSchemePre` (`nightfox.nvim`, `github-nvim-theme`) autocmds.
- Updated `install.sh` to install, prune inactive plugins, and update active plugins via `vim.pack`.

## Tree-sitter Migration

Switched from the archived `nvim-treesitter/nvim-treesitter` (`master` branch) to:
- Native Neovim 0.13 Tree-sitter highlighting (`vim.treesitter.start()` / `vim.treesitter.stop()` in `custom/autocmds.lua`, `custom/gui.lua`, and `custom/terminal.lua`) and the 8 parsers bundled with Neovim 0.13 (`c`, `diff`, `lua`, `markdown`, `markdown_inline`, `query`, `vim`, `vimdoc`).
- `romus204/tree-sitter-manager.nvim` for managing additional parsers/queries (requires `tree-sitter` CLI on `${PATH}`, e.g. `mise use --global tree-sitter`).
- `nvim-mini/mini.ai` backed by `nvim-treesitter/nvim-treesitter-textobjects` (`branch = "main"`) for `queries/*/textobjects.scm`.
