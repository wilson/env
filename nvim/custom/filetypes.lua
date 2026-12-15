-----------------------------------------------------------
-- Custom filetype detection rules
-----------------------------------------------------------
local M = {}

function M.setup()
  vim.filetype.add({
    pattern = {
      -- Zsh autoload functions (excludes dotfiles like .gitignore and subdirectories)
      [".*/zsh/functions/[^/.][^/]*"] = "zsh",
    },
  })
end

return M
