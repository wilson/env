------------------------------------------
-- Package configuration using vim.pack
------------------------------------------
local M = {}

local function gh(repo)
  return "https://github.com/" .. repo
end

local EAGER_PLUGINS = {
  -- Color scheme
  gh("bluz71/vim-moonfly-colors"),

  -- JSON/YAML Schema Store (consumed by jsonls and yamlls)
  gh("b0o/schemastore.nvim"),

  -- LSP server definitions (for native vim.lsp.config/enable)
  gh("neovim/nvim-lspconfig"),

  -- Autocompletion and sources
  gh("hrsh7th/cmp-nvim-lsp"),
  gh("hrsh7th/cmp-buffer"),
  gh("hrsh7th/cmp-path"),
  gh("hrsh7th/nvim-cmp"),

  -- Tree-sitter parser & query manager (highlighting handled natively in autocmds.lua)
  gh("romus204/tree-sitter-manager.nvim"),

  -- Semantic a/i text objects backed by nvim-treesitter-textobjects .scm queries
  -- (main branch ships queries/ and lua/ only, with no plugin/ startup scripts)
  { src = gh("nvim-treesitter/nvim-treesitter-textobjects"), version = "main" },
  gh("nvim-mini/mini.ai"),

  -- Asynchronous code linter
  gh("mfussenegger/nvim-lint"),
}

local LAZY_PLUGINS = {
  -- Optional alternate color schemes (loaded on demand via ColorSchemePre)
  gh("EdenEast/nightfox.nvim"),
  gh("projekt0n/github-nvim-theme"),

  -- Markdown rendering (loaded on demand via FileType markdown)
  gh("MeanderingProgrammer/render-markdown.nvim"),
}

local NO_ITALIC_STYLES = {
  comments = "NONE",
  keywords = "NONE",
  functions = "NONE",
  strings = "NONE",
  variables = "NONE",
}

local RENDER_MARKDOWN_OPTS = {
  -- Render in Normal, Command, and Terminal modes; keeps Insert/Visual "raw."
  render_modes = { "n", "c", "t" },
  completions = {
    lsp = { enabled = true },
  },
  -- Avoids requiring mini.icons or nvim-web-devicons.
  code = {
    sign = false,
    style = "normal",
    width = "block",
    left_pad = 2,
    right_pad = 2,
  },
  heading = {
    sign = false,
    -- ASCII-safe / minimal markers, to avoid requiring "Nerd Font" icons.
    icons = { "# ", "## ", "### ", "#### ", "##### ", "###### " },
  },
  bullet = {
    icons = { "-", "*", "+", "-" },
  },
  checkbox = {
    unchecked = { icon = "[ ] " },
    checked = { icon = "[x] " },
  },
  anti_conceal = {
    enabled = true,
    -- Keeps code block backgrounds and table borders stable when the cursor is on the relevant line.
    -- Hopefully minimizes jitter when in Neovide.
    ignore = {
      code_background = true,
      head_background = true,
      sign = true,
      table_border = true,
    },
  },
  latex = { enabled = false },
}

-- Ensure vim.pack's site directory under stdpath("data") (respecting $XDG_DATA_HOME) is on 'packpath'
local function ensure_pack_site_on_packpath()
  local site_dir = vim.fs.joinpath(vim.fn.stdpath("data"), "site")
  if not vim.tbl_contains(vim.opt.packpath:get(), site_dir) then
    vim.opt.packpath:prepend(site_dir)
  end
end

-- Configure native vim.lsp.config(), vim.lsp.enable(), and LspAttach keymaps
local function setup_lsp(languages_config)
  -- Standard keybindings for all LSP servers via LspAttach
  -- (preserves per-server on_attach hooks shipped by nvim-lspconfig)
  vim.api.nvim_create_autocmd("LspAttach", {
    group = vim.api.nvim_create_augroup("custom_lsp_attach", { clear = true }),
    callback = function(args)
      _G.require_and_setup("custom.keymaps", "setup_lsp", args.buf)
    end,
    desc = "Configure buffer-local LSP keymaps on attach",
  })

  -- Global LSP capabilities (with cmp integration if available)
  local capabilities = vim.lsp.protocol.make_client_capabilities()
  local cmp_nvim_lsp = _G.require_and_setup("cmp_nvim_lsp", false)
  if cmp_nvim_lsp then
    capabilities = cmp_nvim_lsp.default_capabilities(capabilities)
  end
  vim.lsp.config("*", {
    capabilities = capabilities,
  })

  -- Apply server-specific configurations via native vim.lsp.config()
  local server_settings = languages_config.server_settings or {}
  for server_name, raw_cfg in pairs(server_settings) do
    local server_config = {}
    for k, v in pairs(raw_cfg) do
      if k ~= "setup" then
        server_config[k] = vim.deepcopy(v)
      end
    end
    if type(raw_cfg.setup) == "function" then
      raw_cfg.setup(server_config)
    end
    vim.lsp.config(server_name, server_config)
  end

  -- Enable configured LSP servers via native Neovim LSP (binaries managed by mise)
  vim.lsp.enable(languages_config.language_servers or {})
end

-- Configure nvim-cmp autocompletion
local function setup_cmp()
  local cmp = _G.require_and_setup("cmp", false)
  if not cmp then
    return
  end

  cmp.setup({
    snippet = {
      expand = function(args)
        vim.snippet.expand(args.body)
      end,
    },
    mapping = cmp.mapping.preset.insert({
      ["<C-d>"] = cmp.mapping.scroll_docs(-4),
      ["<C-f>"] = cmp.mapping.scroll_docs(4),
      ["<C-Space>"] = cmp.mapping.complete(),
      ["<C-e>"] = cmp.mapping.abort(),
      ["<CR>"] = cmp.mapping.confirm({ select = true }),
      ["<Tab>"] = cmp.mapping(function(fallback)
        if cmp.visible() then
          cmp.select_next_item()
        elseif vim.snippet.active({ direction = 1 }) then
          vim.snippet.jump(1)
        else
          fallback()
        end
      end, { "i", "s" }),
      ["<S-Tab>"] = cmp.mapping(function(fallback)
        if cmp.visible() then
          cmp.select_prev_item()
        elseif vim.snippet.active({ direction = -1 }) then
          vim.snippet.jump(-1)
        else
          fallback()
        end
      end, { "i", "s" }),
    }),
    sources = cmp.config.sources({
      { name = "nvim_lsp" },
      { name = "buffer" },
      { name = "path" },
    }),
  })
end

-- Configure tree-sitter-manager.nvim
local function setup_treesitter_manager(languages_config, is_headless)
  local tsm = _G.require_and_setup("tree-sitter-manager", false)
  if not tsm then
    return
  end

  -- Neovim 0.13+ bundles these parsers and queries natively
  local bundled_parsers = {
    "c", "diff", "lua", "markdown", "markdown_inline", "query", "vim", "vimdoc",
  }
  local noauto_install = vim.list_extend(
    vim.deepcopy(bundled_parsers),
    vim.tbl_values(languages_config.treesitter_disabled_filetypes or {})
  )
  -- On Windows under MSYS2, point native tree-sitter CLI at the subsystem compiler
  -- so parser builds don't look for MSVC cl.exe when launched outside zsh.
  if vim.fn.has("win32") == 1 and vim.env.MSYSTEM then
    if not vim.env.CC then
      if vim.fn.executable("gcc") == 1 then
        vim.env.CC = "gcc"
      elseif vim.fn.executable("clang") == 1 then
        vim.env.CC = "clang"
      end
    end
    if not vim.env.CXX then
      if vim.fn.executable("g++") == 1 then
        vim.env.CXX = "g++"
      elseif vim.fn.executable("clang++") == 1 then
        vim.env.CXX = "clang++"
      end
    end
  end

  -- Only attempt background parser builds in interactive UI sessions when tree-sitter CLI
  -- is on $PATH; headless runs (e.g. install.sh vim.pack updates) would otherwise spawn
  -- async builds and abort them mid-flight on :qa!, racing with explicit :TSInstallSync.
  local has_ts_cli = vim.fn.executable("tree-sitter") == 1
  local allow_async_install = has_ts_cli and not is_headless
  tsm.setup({
    assume_installed = bundled_parsers,
    noauto_install = noauto_install,
    ensure_installed = allow_async_install and (languages_config.treesitter_parsers or {}) or {},
    auto_install = allow_async_install,
    -- Managed natively via vim.treesitter.start()/stop() for GUIMode/TerminalMode
    highlight = false,
    nerdfont = false,
  })
end

-- Configure mini.ai semantic text objects
local function setup_mini_ai()
  local ai = _G.require_and_setup("mini.ai", false)
  if not ai then
    return
  end

  ai.setup({
    custom_textobjects = {
      f = ai.gen_spec.treesitter({ a = "@function.outer", i = "@function.inner" }),
      c = ai.gen_spec.treesitter({ a = "@class.outer", i = "@class.inner" }),
    },
  })
end

-- Parse `zsh -n <file>` stderr lines (`<path>:<line>: <message>`) into Neovim diagnostics.
local function parse_zsh_syntax_output(output, bufnr)
  local diagnostics = {}
  local max_lnum = math.max(vim.api.nvim_buf_line_count(bufnr) - 1, 0)
  for line in vim.gsplit(output, "\n", { plain = true, trimempty = true }) do
    local lnum_str, msg = line:match(":(%d+):%s*(.+)$")
    if lnum_str and msg then
      diagnostics[#diagnostics + 1] = {
        lnum = math.min(math.max(tonumber(lnum_str) - 1, 0), max_lnum),
        col = 0,
        severity = vim.diagnostic.severity.ERROR,
        source = "zsh",
        message = msg,
      }
    end
  end
  return diagnostics
end

-- Configure nvim-lint and :Lint command
local function setup_lint(languages_config)
  local nvim_lint = _G.require_and_setup("lint", false)
  if not nvim_lint then
    return
  end

  -- Register `zsh -n` syntax checking for zsh buffers (shellcheck doesn't support zsh).
  nvim_lint.linters.zsh = {
    name = "zsh",
    cmd = "zsh",
    stdin = false,
    args = { "-n" },
    stream = "stderr",
    ignore_exitcode = true,
    parser = parse_zsh_syntax_output,
  }

  nvim_lint.linters_by_ft = languages_config.linters_by_ft or {}

  ---@diagnostic disable-next-line: param-type-mismatch
  vim.api.nvim_create_autocmd({ "BufWritePost", "BufEnter" }, {
    group = vim.api.nvim_create_augroup("custom_nvim_lint", { clear = true }),
    callback = function()
      require("lint").try_lint()
    end,
    desc = "Run configured nvim-lint linters on buffer enter/save",
  })

  vim.api.nvim_create_user_command("Lint", function()
    require("lint").try_lint()
  end, {})
end

-- Lazy-load optional color schemes before Neovim sources their colors/ scripts
local function setup_lazy_colorschemes(group)
  vim.api.nvim_create_autocmd("ColorSchemePre", {
    group = group,
    pattern = "*fox",
    once = true,
    callback = function()
      if not pcall(vim.cmd.packadd, "nightfox.nvim") then
        return
      end
      local nightfox = _G.require_and_setup("nightfox", false)
      if nightfox then
        nightfox.setup({ options = { styles = vim.deepcopy(NO_ITALIC_STYLES) } })
      end
    end,
    desc = "Lazy-load nightfox.nvim before applying a *fox colorscheme",
  })

  vim.api.nvim_create_autocmd("ColorSchemePre", {
    group = group,
    pattern = "github_*",
    once = true,
    callback = function()
      if not pcall(vim.cmd.packadd, "github-nvim-theme") then
        return
      end
      local github_theme = _G.require_and_setup("github-theme", false)
      if github_theme then
        github_theme.setup({ options = { styles = vim.deepcopy(NO_ITALIC_STYLES) } })
      end
    end,
    desc = "Lazy-load github-nvim-theme before applying a github_* colorscheme",
  })
end

-- Lazy-load render-markdown.nvim on first markdown buffer
local function setup_lazy_render_markdown(group)
  vim.api.nvim_create_autocmd("FileType", {
    group = group,
    pattern = "markdown",
    once = true,
    callback = function(args)
      -- Add to runtimepath first so setup() runs before plugin/render-markdown.lua initializes
      if not pcall(vim.cmd.packadd, { "render-markdown.nvim", bang = true }) then
        return
      end
      local render_md = _G.require_and_setup("render-markdown", false)
      if not render_md then
        return
      end
      render_md.setup(RENDER_MARKDOWN_OPTS)
      vim.api.nvim_buf_call(args.buf, function()
        vim.cmd.packadd("render-markdown.nvim")
      end)
    end,
    desc = "Lazy-load render-markdown.nvim on first markdown buffer",
  })
end

-- Initialize vim.pack and configure plugins
function M.setup()
  local languages_config = _G.require_and_setup("custom.languages", false) or {}
  local utils = _G.require_and_setup("custom.utils", false)

  -- Disable moonfly italics before UIEnter applies :colorscheme moonfly
  vim.g.moonflyItalics = false

  ensure_pack_site_on_packpath()

  local is_headless = utils and utils.is_headless() or false
  local confirm = not is_headless
  vim.pack.add(EAGER_PLUGINS, { confirm = confirm })
  vim.pack.add(LAZY_PLUGINS, { confirm = confirm, load = function() end })

  setup_lsp(languages_config)
  setup_cmp()
  setup_treesitter_manager(languages_config, is_headless)
  setup_mini_ai()
  setup_lint(languages_config)

  local lazy_group = vim.api.nvim_create_augroup("custom_lazy_plugins", { clear = true })
  setup_lazy_colorschemes(lazy_group)
  setup_lazy_render_markdown(lazy_group)
end

return M
