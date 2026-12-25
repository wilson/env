-----------------------------------------------------------
-- Custom filetype detection rules
-----------------------------------------------------------
local M = {}

function M.setup()
  vim.filetype.add({
    pattern = {
      -- Zsh autoload functions (excludes dotfiles like .gitignore and subdirectories)
      [".*/zsh/functions/[^/.][^/]*"] = "zsh",
      -- OpenSSH client configs outside Neovim's built-in ~/.ssh/config and ~/.ssh/*.conf rules
      [".*/%.ssh/config%.local"] = "sshconfig",
      [".*/ssh/config"] = "sshconfig",
    },
  })
end

return M
