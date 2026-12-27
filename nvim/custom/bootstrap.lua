------------------------------------------
-- Headless bootstrap/sync helpers invoked by install.sh
-- (Not loaded during normal interactive Neovim startup)
------------------------------------------
local M = {}

local function write_line(msg)
  io.write(msg .. "\n")
  io.flush()
end

-- Remove inactive vim.pack plugins and update all active plugins.
function M.sync_plugins()
  local inactive = {}
  for _, plug in ipairs(vim.pack.get(nil, { info = false })) do
    if not plug.active then
      inactive[#inactive + 1] = plug.spec.name
    end
  end
  if #inactive > 0 then
    write_line("Removing inactive Neovim plugins: " .. table.concat(inactive, ", "))
    vim.pack.del(inactive)
  end
  vim.pack.update(nil, { force = true })
end

-- Re-point query symlinks that target an older tree-sitter-manager.nvim location.
local function repair_query_symlinks(cfg, util)
  local query_dir = cfg.cfg.query_dir
  if not (query_dir and vim.uv.fs_stat(query_dir)) then
    return
  end

  local relinked = {}
  for name, ftype in vim.fs.dir(query_dir) do
    if ftype == "link" then
      local qpath = vim.fs.joinpath(query_dir, name)
      local expected = vim.fs.normalize(vim.fs.joinpath(util.PLUGIN_ROOT, "runtime/queries", name))
      local target = vim.uv.fs_readlink(qpath)
      if target and vim.fs.normalize(target) ~= expected and vim.uv.fs_stat(expected) then
        vim.fs.rm(qpath, { force = true })
        if vim.uv.fs_symlink(expected, qpath, { dir = true }) then
          relinked[#relinked + 1] = name
        end
      end
    end
  end

  if #relinked > 0 then
    table.sort(relinked)
    write_line("Repaired Tree-sitter query symlinks: " .. table.concat(relinked, ", "))
  end
end

-- Repair Tree-sitter query symlinks and synchronously install any missing parsers.
function M.sync_treesitter()
  local ok_langs, langs = pcall(require, "custom.languages")
  local ok_cfg, cfg = pcall(require, "tree-sitter-manager.config")
  local ok_util, util = pcall(require, "tree-sitter-manager.util")
  if not (ok_langs and ok_cfg and ok_util) then
    return
  end

  repair_query_symlinks(cfg, util)

  local missing = {}
  for _, parser in ipairs(langs.treesitter_parsers or {}) do
    if not util.is_installed(parser) then
      missing[#missing + 1] = parser
    end
  end

  if #missing > 0 then
    write_line("Installing missing Tree-sitter parsers: " .. table.concat(missing, ", "))
    vim.cmd("TSInstallSync " .. table.concat(missing, " "))
  end
end

return M
