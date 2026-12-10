# Pending

Nothing currently!

# Complete

## Tree-sitter Migration

Switched from the archived `nvim-treesitter/nvim-treesitter` (`master` branch) to:
- Native Neovim 0.13 Tree-sitter highlighting (`vim.treesitter.start()` / `vim.treesitter.stop()` in `custom/autocmds.lua`, `custom/gui.lua`, and `custom/terminal.lua`) and the 8 parsers bundled with Neovim 0.13 (`c`, `diff`, `lua`, `markdown`, `markdown_inline`, `query`, `vim`, `vimdoc`).
- `romus204/tree-sitter-manager.nvim` for managing additional parsers/queries (requires `tree-sitter` CLI on `${PATH}`, e.g. `mise use --global tree-sitter`).
- `nvim-mini/mini.ai` backed by `nvim-treesitter/nvim-treesitter-textobjects` (`branch = "main"`) for `queries/*/textobjects.scm`.
