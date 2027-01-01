.PHONY: all lint lint-sh lint-lua lint-zsh lint-py lint-json lint-toml install

all: lint

lint: lint-sh lint-lua lint-zsh lint-py lint-json lint-toml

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
	@set --; \
	for f in zsh/.zshenv zsh/.zshrc zsh/.*.zsh zsh/functions/*; do \
		[ -f "$$f" ] || continue; \
		zsh -n "$$f"; \
		set -- "$$@" "$$f"; \
	done; \
	if command -v shuck >/dev/null 2>&1; then \
		shuck check --no-cache "$$@"; \
	fi
	@echo "zsh syntax check OK"

lint-py:
	@set --; \
	for f in zsh/lib/*.py scripts/*.py scripts/*/*.py; do \
		[ -f "$$f" ] || continue; \
		set -- "$$@" "$$f"; \
	done; \
	if [ "$$#" -gt 0 ]; then \
		ruff check "$$@" && ty check --python-version 3.13 "$$@"; \
	fi

lint-json:
	jq empty nvim/.luarc.json nvim/custom/fonts.json nvim/nvim-pack-lock.json
	@echo "JSON validation OK"

lint-toml:
	@uv run --no-project python -c 'import sys, tomllib; [tomllib.load(open(p, "rb")) for p in sys.argv[1:]]' \
		mise/conf.d/*.toml neovide/*.toml
	@echo "TOML validation OK"

install:
	./install.sh
