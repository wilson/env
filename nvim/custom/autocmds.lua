-----------------------------------------------------------
-- Filetype-specific overrides
-----------------------------------------------------------
local M = {}

function M.setup()
  vim.api.nvim_create_autocmd("FileType", {
    pattern = "make",
    callback = function()
      vim.opt_local.expandtab = false
    end,
    desc = "Ensure hard tabs are used in Makefiles",
  })

  vim.api.nvim_create_autocmd("FileType", {
    pattern = { "gitcommit", "diff" },
    callback = function()
      vim.opt_local.list = false
    end,
    desc = "Disable 'listchars' highlighting on blank unified diff lines",
  })

  local languages = _G.require_and_setup("custom.languages", false)

  vim.api.nvim_create_autocmd("FileType", {
    callback = function(args)
      if not vim.g.terminal_mode and languages then
        languages.start_treesitter(args.buf)
      end
    end,
    desc = "Enable native Tree-sitter highlighting outside TerminalMode",
  })

  vim.api.nvim_create_autocmd("ColorScheme", {
    pattern = "*",
    callback = function()
      vim.api.nvim_set_hl(0, "Whitespace", { fg = "#ff0055", bold = true })
      vim.api.nvim_set_hl(0, "NonText", { fg = "#ff0055", bold = true })
      vim.api.nvim_set_hl(0, "SpecialKey", { fg = "#ff0055", bold = true })
    end,
    desc = "Apply high contrast to whitespace characters",
  })
end

return M
