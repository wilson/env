.PHONY: all lint lint-sh lint-lua lint-zsh lint-json lint-toml install

all: lint

lint: lint-sh lint-lua lint-zsh lint-json lint-toml

lint-sh:
	@set -- install.sh; \
	for f in mise/*.sh scripts/*.sh scripts/*/*.sh; do \
		[ -f "$$f" ] || continue; \
		set -- "$$@" "$$f"; \
	done; \
	shellcheck "$$@"

lint-lua:
	luacheck --config nvim/.luacheckrc nvim/init.lua nvim/custom/*.lua
	luacheck wezterm/wezterm.lua

lint-zsh:
	@for f in zsh/.zshenv zsh/.zshrc zsh/.*.zsh zsh/functions/*; do \
		[ -f "$$f" ] || continue; \
		zsh -n "$$f"; \
	done
	@echo "zsh syntax check OK"

lint-json:
	jq empty nvim/.luarc.json nvim/custom/fonts.json nvim/nvim-pack-lock.json
	@echo "JSON validation OK"

lint-toml:
	@uv run --no-project python -c 'import sys, tomllib; [tomllib.load(open(p, "rb")) for p in sys.argv[1:]]' \
		mise/conf.d/*.toml neovide/config.toml
	@echo "TOML validation OK"

install:
	./install.sh
