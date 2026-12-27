------------------------------------------
-- Implements GUI-mode behaviors
------------------------------------------
local M = {}

function M.apply_gui_mode(theme)
  vim.g.terminal_mode = false
  vim.opt.termguicolors = true

  local utils = _G.require_and_setup("custom.utils", false)
  if utils and utils.is_gui_environment() then
    local fonts = _G.require_and_setup("custom.fonts", false)
    if fonts then
      fonts.set_best_font()
    end
  end

  if theme then
    local available = vim.fn.getcompletion(theme, "color")
    if vim.tbl_contains(available, theme) then
      vim.cmd("colorscheme " .. theme)
    else
      vim.notify("Colorscheme '" .. theme .. "' not found. Colorscheme not applied.", vim.log.levels.WARN)
    end
  end

  local languages = _G.require_and_setup("custom.languages", false)
  if languages then
    for _, buf in ipairs(vim.api.nvim_list_bufs()) do
      if vim.api.nvim_buf_is_loaded(buf) then
        languages.start_treesitter(buf)
      end
    end
  end

  -- Apply GUI appearance settings
  if vim.fn.exists("*GuiLinespace") == 1 then vim.cmd("GuiLinespace 1") end
  if vim.fn.exists("*GuiPopupmenu") == 1 then vim.cmd("GuiPopupmenu 0") end
  if vim.fn.exists("*GuiTabline") == 1 then vim.cmd("GuiTabline 0") end
  if vim.fn.has("macunix") == 1 and vim.fn.exists("*GuiMacPrefix") == 1 then
    vim.cmd("GuiMacPrefix e")
  end

  ---@diagnostic disable-next-line: param-type-mismatch
  vim.api.nvim_exec_autocmds("User", { pattern = "GUIModeApplied" })
end

function M.setup()
  if vim.g.neovide then
    -- Restore last window position across launches (avoids Windows CW_USEDEFAULT cascading)
    vim.g.neovide_remember_window_position = true
  end

  -- Legacy GUI clients might still fire these events later
  ---@diagnostic disable-next-line: param-type-mismatch
  vim.api.nvim_create_autocmd("User", {
    pattern = {"GuiLoaded", "GUIEnter"},
    callback = function()
      if vim.g.terminal_mode then
        vim.schedule(function()
          if vim.fn.exists(":GUIMode") == 2 then
            vim.cmd("GUIMode")
          end
        end)
      end
    end,
    desc = "Enable GUI mode for legacy GUI clients"
  })
end

return M
