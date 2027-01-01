------------------------------------------
-- Configuration for language servers and linters
-- This file is shared between Neovim and install.sh
------------------------------------------

local M = {}

-- Language servers enabled via native vim.lsp.enable()
-- Binaries are managed by mise (see mise/conf.d/10-neovim.toml)
M.language_servers = {
  "lua_ls",             -- Lua language server
  "rust_analyzer",      -- Rust language server
  "pyright",            -- Python language server
  "ruby_lsp",           -- Ruby language server (was ruby_ls)
  "vtsls",              -- TypeScript/JavaScript language server (was tsserver)
  "html",               -- HTML language server
  "cssls",              -- CSS language server
  "jsonls",             -- JSON language server
  "tombi",              -- TOML language server
  "yamlls",             -- YAML language server
  "luau_lsp",           -- Luau language server
  "bashls",             -- Bash language server
  "shuck",              -- Zsh language server (shuck server)
}

-- Linters configured for nvim-lint (installed via mise, OS packages, or rustup)
M.linters = {
  "luacheck",     -- Lua linter
  "ruff",         -- Python linter (replaces pylint)
  "mypy",         -- Python type checker
  "eslint_d",     -- JavaScript/TypeScript linter
  "rubocop",      -- Ruby linter
  "clippy",       -- Rust linter
  "shellcheck",   -- Shell script linter for POSIX sh and Bash
}

-- Mapping of linters to file types
M.linters_by_ft = {
  lua = {"luacheck"},
  python = {"ruff", "mypy"},  -- ruff instead of pylint
  javascript = {"eslint_d"},
  typescript = {"eslint_d"},
  ruby = {"rubocop"},
  rust = {"clippy"},
  sh = {"shellcheck"},
  bash = {"shellcheck"},
  zsh = {"zsh"},
}

-- Additional Tree-sitter parsers to install via tree-sitter-manager.nvim
-- (Neovim 0.13+ bundles c, diff, lua, markdown, markdown_inline, query, vim, and vimdoc)
M.treesitter_parsers = {
  -- Programming languages
  "rust", "python", "ruby", "javascript", "typescript", "html", "css",
  -- Config file formats
  "json", "toml", "yaml", "xml",
  -- Shell
  "bash",
  -- Git formats
  "gitcommit", "git_rebase", "gitattributes", "gitignore",
}

-- Filetypes exempted from native vim.treesitter.start() in favor of bundled Vim syntax.
-- Maps Neovim filetype -> Tree-sitter parser name (also suppresses auto_install).
M.treesitter_disabled_filetypes = {
  -- tree-sitter's ssh_config grammar fails to parse OpenSSH's `^` prepend modifier
  -- (e.g. `HostKeyAlgorithms ^ssh-mldsa44-ed25519`), producing an ERROR node with no
  -- highlight; Neovim's bundled syntax/sshconfig.vim handles it and PQ algorithms cleanly.
  sshconfig = "ssh_config",
}

-- Start native Tree-sitter highlighting for a buffer unless its filetype is exempted.
function M.start_treesitter(buf)
  local ft = vim.bo[buf].filetype
  if ft ~= "" and not M.treesitter_disabled_filetypes[ft] then
    pcall(vim.treesitter.start, buf)
  end
end

-- Server-specific configurations for LSP
-- These will be passed to the respective language server setup
M.server_settings = {
  -- Lua language server configuration
  lua_ls = {
    settings = {
      Lua = {
        runtime = {
          version = "LuaJIT",
        },
        diagnostics = {
          globals = { "vim" },  -- Recognize vim global
        },
        workspace = {
          checkThirdParty = false,
        },
        telemetry = {
          enable = false,
        },
      },
    },
  },
  -- Rust analyzer configuration
  rust_analyzer = {
    settings = {
      ["rust-analyzer"] = {
        imports = {
          granularity = {
            group = "module",
          },
        },
        checkOnSave = {
          command = "clippy",
        },
        inlayHints = {
          enable = true,
          typeHints = {
            enable = true,
          },
          parameterHints = {
            enable = true,
          },
        },
      },
    },
  },
  -- Python configuration
  pyright = {
    settings = {
      python = {
        analysis = {
          autoSearchPaths = true,
          diagnosticMode = "workspace",
          useLibraryCodeForTypes = true,
        },
      },
    },
  },
  -- Ruby LSP configuration
  ruby_lsp = {
    -- Scope to Bundler projects so ruby-lsp doesn't generate .ruby-lsp/ in non-Ruby repos
    root_markers = { "Gemfile" },
    workspace_required = true,
    init_options = {
      formatter = true,
    },
    settings = {
      rubocop = {
        enable = true,
        configFilePath = ".rubocop.yml",
      },
    },
  },
  -- JSON configuration with schema support
  jsonls = {
    settings = {
      json = {
        validate = { enable = true },
      },
    },
    setup = function(server)
      -- Check if schemastore plugin is available
      local schemastore = _G.require_and_setup("schemastore", false)
      -- Only apply schema settings if schemastore is available
      if schemastore then
        -- Ensure server.settings.json exists
        server.settings = server.settings or {}
        server.settings.json = server.settings.json or {}
        -- Apply schemas (excluding overly greedy filename globs)
        server.settings.json.schemas = schemastore.json.schemas({
          ignore = {
            -- Matches any `*-index.json`
            "MongoDB Atlas Search Index Definition",
          },
        })
      end
    end,
  },
  -- YAML configuration
  yamlls = {
    -- Limit to standard 'yaml' filetype to avoid unknown compound filetypes
    -- (yaml.docker-compose, yaml.gitlab, yaml.helm-values) from nvim-lspconfig
    filetypes = { "yaml" },
    settings = {
      yaml = {
        schemaStore = {
          enable = true,
          url = "https://www.schemastore.org/api/json/catalog.json",
        },
      },
    },
    setup = function(server)
      -- Will only be used if schemastore plugin is installed
      local schemastore = _G.require_and_setup("schemastore", false)
      if schemastore then
        -- Ensure settings.yaml exists
        server.settings = server.settings or {}
        server.settings.yaml = server.settings.yaml or {}
        -- Disable yamlls's built-in schemaStore when using schemastore.nvim
        server.settings.yaml.schemaStore = { enable = false, url = "" }
        -- Apply schemas
        server.settings.yaml.schemas = schemastore.yaml.schemas()
      end
    end,
  },
  -- TOML configuration
  tombi = {
    settings = {
      tombi = {
        lsp = {
          diagnostic = {
            enabled = true,
          },
          formatting = {
            enabled = true,
          },
        },
      },
    },
  },
  -- TypeScript/JavaScript configuration
  vtsls = {
    settings = {
      typescript = {
        inlayHints = {
          includeInlayParameterNameHints = "all",
          includeInlayParameterNameHintsWhenArgumentMatchesName = false,
          includeInlayFunctionParameterTypeHints = true,
          includeInlayVariableTypeHints = true,
          includeInlayPropertyDeclarationTypeHints = true,
          includeInlayFunctionLikeReturnTypeHints = true,
          includeInlayEnumMemberValueHints = true,
        },
        format = {
          enable = true,
          indentSize = 2,
        },
      },
      javascript = {
        inlayHints = {
          includeInlayParameterNameHints = "all",
          includeInlayParameterNameHintsWhenArgumentMatchesName = false,
          includeInlayFunctionParameterTypeHints = true,
          includeInlayVariableTypeHints = true,
          includeInlayPropertyDeclarationTypeHints = true,
          includeInlayFunctionLikeReturnTypeHints = true,
          includeInlayEnumMemberValueHints = true,
        },
        format = {
          enable = true,
          indentSize = 2,
        },
      },
    },
  },
  -- Bash/sh language server (zsh excluded: bashls invokes shellcheck and tree-sitter-bash)
  bashls = {
    filetypes = { "sh", "bash" },
    settings = {
      bashIde = {
        shellcheckPath = "shellcheck",
      },
    },
  },
  -- Zsh language server (native zsh diagnostics, hover, and formatting via shuck)
  shuck = {
    cmd = { "shuck", "server" },
    filetypes = { "zsh" },
    root_markers = { "shuck.toml", ".git" },
  },
}

return M
