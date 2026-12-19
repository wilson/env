------------------------------------------
-- Package configuration using Lazy.nvim
------------------------------------------
local M = {}

-- Configure Mason v2, native vim.lsp.config(), and LspAttach keymaps
local function setup_lsp(languages_config)
  require("mason").setup()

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

  -- Set up mason-lspconfig v2, scoping automatic_enable to configured servers
  -- so stale Mason installs aren't enabled after removal from language_servers
  local language_servers = languages_config.language_servers or {}
  require("mason-lspconfig").setup({
    ensure_installed = language_servers,
    automatic_enable = language_servers,
  })
end

-- Configure Lazy.nvim and set up plugins
function M.build_specs(languages_config)
  -- Define plugin specs
  local plugins = {
    -- Color schemes
    {
      "bluz71/vim-moonfly-colors",
      lazy = false,
      priority = 1000, -- Load before other plugins
      config = function()
        -- Disable all italics
        vim.g.moonflyItalics = false
      end,
    },
    {
      "EdenEast/nightfox.nvim",
      lazy = true,
      config = function()
        require("nightfox").setup({
          options = {
            styles = {
              comments = "NONE",
              keywords = "NONE",
              functions = "NONE",
              strings = "NONE",
              variables = "NONE",
            }
          }
        })
      end
    },
    {
      "projekt0n/github-nvim-theme",
      lazy = true,
      config = function()
        require("github-theme").setup({
          options = {
            styles = {
              comments = "NONE",
              keywords = "NONE",
              functions = "NONE",
              strings = "NONE",
              variables = "NONE",
            }
          }
        })
      end
    },


    -- JSON/YAML Schema Store
    {
      "b0o/schemastore.nvim",
      priority = 950, -- Load early to ensure it's available for LSP setup
    },

    -- Mason, mason-lspconfig and LSP configuration in one place
    {
      "mason-org/mason.nvim",
      priority = 900,
      dependencies = {
        "mason-org/mason-lspconfig.nvim",
        "neovim/nvim-lspconfig",
        "hrsh7th/cmp-nvim-lsp",
      },
      config = function()
        setup_lsp(languages_config)
      end,
    },

    -- Autocompletion
    {
      "hrsh7th/nvim-cmp",
      dependencies = {
        "hrsh7th/cmp-nvim-lsp",
        "hrsh7th/cmp-buffer",
        "hrsh7th/cmp-path",
      },
      config = function()
        local cmp = require("cmp")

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
      end,
    },

    -- Tree-sitter parser & query manager (highlighting handled natively in autocmds.lua)
    {
      "romus204/tree-sitter-manager.nvim",
      config = function()
        -- Neovim 0.13+ bundles these parsers and queries natively
        local bundled_parsers = {
          "c", "diff", "lua", "markdown", "markdown_inline", "query", "vim", "vimdoc",
        }
        -- Only attempt parser builds when tree-sitter CLI is installed on $PATH
        local has_ts_cli = vim.fn.executable("tree-sitter") == 1
        require("tree-sitter-manager").setup({
          assume_installed = bundled_parsers,
          noauto_install = bundled_parsers,
          ensure_installed = has_ts_cli and (languages_config.treesitter_parsers or {}) or {},
          auto_install = has_ts_cli,
          -- Managed natively via vim.treesitter.start()/stop() for GUIMode/TerminalMode
          highlight = false,
          nerdfont = false,
        })
      end,
    },

    -- Semantic a/i text objects backed by nvim-treesitter-textobjects .scm queries
    {
      "nvim-mini/mini.ai",
      dependencies = {
        {
          "nvim-treesitter/nvim-treesitter-textobjects",
          branch = "main",
          init = function()
            -- Skip sourcing plugin/ scripts; mini.ai only consumes queries/*/textobjects.scm
            require("lazy.core.loader").disable_rtp_plugin("nvim-treesitter-textobjects")
          end,
          config = function() end,
        },
      },
      config = function()
        local ai = require("mini.ai")
        ai.setup({
          custom_textobjects = {
            f = ai.gen_spec.treesitter({ a = "@function.outer", i = "@function.inner" }),
            c = ai.gen_spec.treesitter({ a = "@class.outer", i = "@class.inner" }),
          },
        })
      end,
    },

    -- Code linter
    {
      "mfussenegger/nvim-lint",
      config = function()
        local nvim_lint = require("lint")

        -- Set up linters based on config
        nvim_lint.linters_by_ft = languages_config.linters_by_ft or {}

        -- Use autocmd to trigger linting on changes
        ---@diagnostic disable-next-line: param-type-mismatch
        vim.api.nvim_create_autocmd({ "BufWritePost", "BufEnter" }, {
          callback = function()
            require("lint").try_lint()
          end,
        })
      end,
    },
    -- Markdown rendering
    {
      "MeanderingProgrammer/render-markdown.nvim",
      ft = { "markdown" },
      opts = {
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
      },
    },
  }
  return plugins
end

-- Initialize Lazy.nvim and configure plugins
function M.setup()
  local languages_config = _G.require_and_setup("custom.languages", false) or {}

  -- Configure lazy.nvim plugin manager if it exists
  local lazypath = vim.fn.stdpath("data") .. "/lazy/lazy.nvim"

  -- Ensure lazy.nvim is installed
  if not vim.uv.fs_stat(lazypath) then
    vim.fn.system({
      "git",
      "clone",
      "--filter=blob:none",
      "https://github.com/folke/lazy.nvim.git",
      "--branch=stable",
      lazypath,
    })
  end
  vim.opt.rtp:prepend(lazypath)

  -- Initialize plugins with lazy.nvim
  local lazy = _G.require_and_setup("lazy", false)
  if not lazy then return end

  -- Configure plugins with lazy.nvim
  lazy.setup(M.build_specs(languages_config))

  -- Add a command to run the linter
  vim.api.nvim_create_user_command("Lint", function()
    require("lint").try_lint()
  end, {})
end

return M
