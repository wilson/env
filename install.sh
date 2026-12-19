#!/bin/sh
# Idempotent cross-platform dotfiles bootstrapper.
# Links configuration directories, installs core packages & mise tools,
# bootstraps Neovim (Lazy, Mason, Tree-sitter), installs IBM Plex Mono,
# and updates cached zsh completions.
set -eu

DOTFILES_DIR="${DOTFILES_DIR:-${HOME}/.dotfiles}"
CONFIG_DIR="${XDG_CONFIG_HOME:-${HOME}/.config}"
DATA_DIR="${XDG_DATA_HOME:-${HOME}/.local/share}"

IBM_PLEX_REPO="https://github.com/IBM/plex"

# TODO - If mise supports OpenTofu on FreeBSD as well, merge setup_opentofu into install_mise_tools
ALL_STAGES="links packages mise fonts neovim zsh opentofu"
ONLY_STAGES=""
SKIP_STAGES=""
DRY_RUN=0

usage() {
  cat << 'EOF'
Usage: install.sh [options]

Idempotently link dotfiles and bootstrap core OS packages, Mise tools,
IBM Plex Mono, Neovim, and zsh tooling.

Stages:
  links, packages, mise, fonts, neovim, zsh

Options:
  --only <stages>  Run only the listed stages (comma-separated or repeatable)
  --skip <stages>  Skip the listed stages (comma-separated or repeatable)
  -n, --dry-run    Preview planned actions without modifying the system
  -h, --help       Show this help message
EOF
}

is_valid_stage() {
  case " ${ALL_STAGES} " in
    *" ${1} "*) return 0 ;;
    *)          return 1 ;;
  esac
}

append_stages() {
  _target="${1}"
  _raw="${2}"

  case "${_raw}" in
    ""|,*|*,|*,,*)
      printf 'Error: invalid stage list: %s\n' "${_raw}" >&2
      printf 'Valid stages: %s\n' "${ALL_STAGES}" >&2
      exit 1
      ;;
  esac

  _old_ifs="${IFS}"
  IFS=","
  set -f
  # shellcheck disable=SC2086
  set -- ${_raw}
  set +f
  IFS="${_old_ifs}"

  for _stage in "$@"; do
    if ! is_valid_stage "${_stage}"; then
      printf 'Error: unknown stage: %s\n' "${_stage}" >&2
      printf 'Valid stages: %s\n' "${ALL_STAGES}" >&2
      exit 1
    fi
    if [ "${_target}" = "only" ]; then
      ONLY_STAGES="${ONLY_STAGES} ${_stage}"
    else
      SKIP_STAGES="${SKIP_STAGES} ${_stage}"
    fi
  done
}

should_run() {
  _stage="${1}"
  if [ -n "${ONLY_STAGES}" ]; then
    case " ${ONLY_STAGES} " in
      *" ${_stage} "*) return 0 ;;
      *)               return 1 ;;
    esac
  fi
  case " ${SKIP_STAGES} " in
    *" ${_stage} "*) return 1 ;;
    *)               return 0 ;;
  esac
}

while [ "$#" -gt 0 ]; do
  case "${1}" in
    --only)
      if [ "$#" -lt 2 ]; then
        printf 'Error: --only requires a stage list.\n' >&2
        exit 1
      fi
      append_stages only "${2}"
      shift
      ;;
    --only=*)
      append_stages only "${1#--only=}"
      ;;
    --skip)
      if [ "$#" -lt 2 ]; then
        printf 'Error: --skip requires a stage list.\n' >&2
        exit 1
      fi
      append_stages skip "${2}"
      shift
      ;;
    --skip=*)
      append_stages skip "${1#--skip=}"
      ;;
    -n|--dry-run)
      DRY_RUN=1
      ;;
    -h|--help)
      usage
      exit 0
      ;;
    *)
      printf 'Error: unknown option: %s\n' "${1}" >&2
      usage >&2
      exit 1
      ;;
  esac
  shift
done

if [ -n "${ONLY_STAGES}" ] && [ -n "${SKIP_STAGES}" ]; then
  printf 'Error: --only and --skip cannot be combined.\n' >&2
  exit 1
fi

if [ ! -d "${DOTFILES_DIR}" ]; then
  printf 'Error: expected dotfiles directory %s was not found.\n' "${DOTFILES_DIR}" >&2
  exit 1
fi

info() { printf '==> %s\n' "$*"; }
warn() { printf 'Warning: %s\n' "$*" >&2; }
dry()  { printf '[dry-run] %s\n' "$*"; }

detect_platform() {
  _uname="$(uname -s)"
  case "${_uname}" in
    Linux*)   PLATFORM="Linux" ;;
    Darwin*)
      PLATFORM="Darwin"
      if [ -x /opt/homebrew/bin/brew ]; then
        PATH="/opt/homebrew/bin:/opt/homebrew/sbin:${PATH}"
        export PATH
      fi
      ;;
    FreeBSD*) PLATFORM="FreeBSD" ;;
    MSYS_NT*) PLATFORM="MSYS2" ;;
    *)        PLATFORM="Unknown" ;;
  esac
}

prepend_mise_shims() {
  _mise_shims="${DATA_DIR}/mise/shims"
  if [ -d "${_mise_shims}" ]; then
    case ":${PATH}:" in
      *":${_mise_shims}:"*) ;;
      *)
        PATH="${_mise_shims}:${PATH}"
        export PATH
        ;;
    esac
  fi
}

# Safely link src -> dst without silently nesting symlinks inside an existing real directory.
link_target() {
  _src="${1}"
  _dst="${2}"

  if [ -L "${_dst}" ]; then
    _cur="$(readlink "${_dst}" || true)"
    if [ "${_cur}" = "${_src}" ]; then
      return 0
    fi
    if [ "${DRY_RUN}" -eq 1 ]; then
      dry "Would update symlink ${_dst} -> ${_src} (currently ${_cur})"
      return 0
    fi
    ln -sfn "${_src}" "${_dst}"
    return 0
  fi

  if [ -e "${_dst}" ]; then
    _backup="${_dst}.bak.$(date +%Y%m%d%H%M%S)"
    if [ "${DRY_RUN}" -eq 1 ]; then
      dry "Would back up ${_dst} to ${_backup} and link ${_src}"
      return 0
    fi
    warn "Moving existing ${_dst} aside to ${_backup} before linking ${_src}"
    mv "${_dst}" "${_backup}"
  fi

  if [ "${DRY_RUN}" -eq 1 ]; then
    dry "Would create symlink ${_dst} -> ${_src}"
    return 0
  fi

  mkdir -p "$(dirname "${_dst}")"
  ln -s "${_src}" "${_dst}"
}

link_dotfiles() {
  info "Linking dotfiles from ${DOTFILES_DIR}"
  if [ "${DRY_RUN}" -eq 0 ]; then
    mkdir -p "${CONFIG_DIR}"
  fi

  for _pkg in "${DOTFILES_DIR}"/*/; do
    [ -d "${_pkg}" ] || continue

    # Strip trailing slash for cross-platform symlink consistency.
    _pkg="${_pkg%/}"
    _pkg_name="$(basename "${_pkg}")"

    # Special-case directories that do not map into ${XDG_CONFIG_HOME}
    case "${_pkg_name}" in
      home) continue ;;
    esac

    link_target "${_pkg}" "${CONFIG_DIR}/${_pkg_name}"

    case "${_pkg_name}" in
      zsh)
        link_target "${_pkg}/.zshenv" "${HOME}/.zshenv"
        ;;
    esac
  done

  # Map legacy configs directly to $HOME with a leading dot.
  if [ -d "${DOTFILES_DIR}/home" ]; then
    for _file_path in "${DOTFILES_DIR}/home"/*; do
      [ -e "${_file_path}" ] || continue
      _filename="$(basename "${_file_path}")"
      link_target "${_file_path}" "${HOME}/.${_filename}"
    done
  fi
}

brew_ensure_formula() {
  _formula="${1}"
  if ! brew list --formula "${_formula}" >/dev/null 2>&1; then
    if [ "${DRY_RUN}" -eq 1 ]; then
      dry "Would install Homebrew formula: ${_formula}"
      return 0
    fi
    info "Installing Homebrew formula: ${_formula}"
    brew install "${_formula}"
  fi
}

brew_ensure_cask() {
  _cask="${1}"
  _app_path="${2:-}"
  if brew list --cask "${_cask}" >/dev/null 2>&1; then
    return 0
  fi
  if [ -n "${_app_path}" ] && [ -e "${_app_path}" ]; then
    return 0
  fi
  if [ "${DRY_RUN}" -eq 1 ]; then
    dry "Would install Homebrew cask: ${_cask}"
    return 0
  fi
  info "Installing Homebrew cask: ${_cask}"
  brew install --cask "${_cask}"
}

install_os_packages() {
  info "Checking core OS packages (${PLATFORM})"

  case "${PLATFORM}" in
    Darwin)
      if ! command -v brew >/dev/null 2>&1; then
        warn "Homebrew not found; install from https://brew.sh/ and re-run install.sh."
        return 0
      fi

      HOMEBREW_NO_ENV_HINTS=1
      HOMEBREW_NO_INSTALL_CLEANUP=1
      export HOMEBREW_NO_ENV_HINTS HOMEBREW_NO_INSTALL_CLEANUP

      for _formula in git zsh neovim mise wget2 curl rsync luacheck btop; do
        brew_ensure_formula "${_formula}"
      done

      brew_ensure_cask neovide-app "/Applications/Neovide.app"
      if ! brew list --cask wezterm >/dev/null 2>&1; then
        brew_ensure_cask wezterm@nightly "/Applications/WezTerm.app"
      fi
      ;;

    FreeBSD)
      if ! command -v pkg >/dev/null 2>&1; then
        warn "FreeBSD pkg not found; skipping OS package installation."
        return 0
      fi
      _missing_pkgs=""
      # Include ripgrep/jq/shellcheck via pkg as a fallback where aqua lacks FreeBSD binaries
      for _pkg in git zsh neovim wget2 curl rsync luacheck btop ripgrep jq shellcheck; do
        if ! pkg info -e "${_pkg}" >/dev/null 2>&1; then
          _missing_pkgs="${_missing_pkgs} ${_pkg}"
        fi
      done
      if [ -n "${_missing_pkgs}" ]; then
        if [ "${DRY_RUN}" -eq 1 ]; then
          dry "Would install FreeBSD packages: ${_missing_pkgs}"
        else
          info "Installing missing FreeBSD packages: ${_missing_pkgs}"
          if [ "$(id -u)" -eq 0 ]; then
            # shellcheck disable=SC2086
            pkg install -y ${_missing_pkgs}
          elif command -v sudo >/dev/null 2>&1; then
            # shellcheck disable=SC2086
            sudo pkg install -y ${_missing_pkgs}
          else
            warn "Run as root or install sudo to install: ${_missing_pkgs}"
          fi
        fi
      fi
      if ! command -v mise >/dev/null 2>&1; then
        warn "mise not found; install via 'pkg install mise' or https://mise.jdx.dev/"
      fi
      ;;

    Linux)
      if [ -f /etc/NIXOS ]; then
        if [ -z "${NIX_LD:-}" ] && [ ! -e /run/current-system/sw/share/nix-ld/lib/ld.so ]; then
          printf 'Error: nix-ld is not enabled on this NixOS host.\n' >&2
          printf 'Set programs.nix-ld.enable = true in NixOS so mise, uv, and Mason prebuilt binaries can execute.\n' >&2
          exit 1
        fi
        _missing_nix=""
        for _tool in git zsh nvim wget2 curl mise luacheck btop make cc unzip; do
          if ! command -v "${_tool}" >/dev/null 2>&1; then
            _missing_nix="${_missing_nix} ${_tool}"
          fi
        done
        if [ -n "${_missing_nix}" ]; then
          warn "Missing NixOS base tools: ${_missing_nix} (declare them in your NixOS systemPackages/flake)."
        fi
      else
        warn "OS package installation is not yet implemented for non-NixOS Linux; skipping."
      fi
      ;;

    MSYS2)
      warn "MSYS2 package installation is not automated; ensure git, zsh, neovim, curl, make, and mise are installed."
      ;;

    *)
      warn "Unsupported platform (${PLATFORM}); skipping OS package installation."
      ;;
  esac
}

latest_ibm_plex_mono_version() {
  if ! command -v git >/dev/null 2>&1; then
    return 1
  fi
  git ls-remote --tags --refs "${IBM_PLEX_REPO}.git" '@ibm/plex-mono@*' 2>/dev/null \
    | sed 's|.*refs/tags/@ibm/plex-mono@||' \
    | awk '/^[0-9]+\.[0-9]+\.[0-9]+$/' \
    | sort -t. -k1,1n -k2,2n -k3,3n \
    | tail -n 1
}

download_file() {
  _url="${1}"
  _out="${2}"
  if command -v wget2 >/dev/null 2>&1; then
    wget2 -q -O "${_out}" "${_url}"
  elif command -v curl >/dev/null 2>&1; then
    curl -fsSL "${_url}" -o "${_out}"
  else
    printf 'Error: neither wget2 nor curl is available to download %s.\n' "${_url}" >&2
    return 1
  fi
}

install_fonts() {
  info "Checking IBM Plex Mono font"

  case "${PLATFORM}" in
    Darwin)
      _font_dir="${HOME}/Library/Fonts"
      if [ -f "${_font_dir}/IBMPlexMono-Regular.otf" ] || \
         [ -f "/Library/Fonts/IBMPlexMono-Regular.otf" ]; then
        return 0
      fi
      ;;
    Linux|FreeBSD)
      _font_dir="${DATA_DIR}/fonts/ibm-plex-mono"
      if [ -f "${_font_dir}/IBMPlexMono-Regular.otf" ]; then
        return 0
      fi
      # On NixOS, respect declaratively installed pkgs.ibm-plex if present
      if [ -f /etc/NIXOS ] && [ -d /run/current-system/sw/share/X11/fonts ] && \
         [ -n "$(find /run/current-system/sw/share/X11/fonts -name 'IBMPlexMono-Regular.otf' 2>/dev/null)" ]; then
        return 0
      fi
      ;;
    *)
      return 0
      ;;
  esac

  if ! command -v unzip >/dev/null 2>&1; then
    warn "unzip not found; cannot extract IBM Plex Mono archive."
    return 0
  fi

  _plex_ver="$(latest_ibm_plex_mono_version || true)"
  if [ -z "${_plex_ver}" ]; then
    warn "Could not resolve latest @ibm/plex-mono release tag; skipping font download."
    return 0
  fi

  if [ "${DRY_RUN}" -eq 1 ]; then
    dry "Would download IBM Plex Mono ${_plex_ver} into ${_font_dir}"
    return 0
  fi

  _plex_url="${IBM_PLEX_REPO}/releases/download/@ibm/plex-mono@${_plex_ver}/ibm-plex-mono.zip"
  _tmp_dir="$(mktemp -d)"
  _archive="${_tmp_dir}/ibm-plex-mono.zip"

  info "Downloading IBM Plex Mono ${_plex_ver}"
  if ! download_file "${_plex_url}" "${_archive}"; then
    rm -rf "${_tmp_dir}"
    return 1
  fi

  mkdir -p "${_font_dir}"
  unzip -q -j -o "${_archive}" "ibm-plex-mono/fonts/complete/otf/*.otf" -d "${_font_dir}"
  rm -rf "${_tmp_dir}"

  if [ "${PLATFORM}" != "Darwin" ] && command -v fc-cache >/dev/null 2>&1; then
    fc-cache -f "${_font_dir}" >/dev/null 2>&1 || true
  fi
}

install_mise_tools() {
  if ! command -v mise >/dev/null 2>&1; then
    if [ "${DRY_RUN}" -eq 1 ]; then
      dry "mise not currently installed; would run 'mise install' after OS packages"
    else
      warn "mise not found; skipping mise tool installation."
    fi
    return 0
  fi

  if [ "${DRY_RUN}" -eq 1 ]; then
    info "Previewing mise tools under ${DOTFILES_DIR}/mise"
    # Read DOTFILES_DIR/mise directly so dry-run works even before symlinks exist.
    MISE_CONFIG_DIR="${DOTFILES_DIR}/mise" mise install --dry-run
    return 0
  fi

  info "Installing tools configured under ${CONFIG_DIR}/mise via mise"
  mise install
  prepend_mise_shims
}

setup_opentofu() {
  if ! command -v tofu >/dev/null 2>&1; then
    if [ "${DRY_RUN}" -eq 1 ]; then
      dry "OpenTofu not currently installed: would create plugin-cache dir if it were"
    else
      warn "OpenTofu not found; skipping plugin-cache dir creation"
    fi
    return 0
  fi

  tofu_plugin_cache_dir="${HOME}/.cache/opentofu/plugin-cache"
  if [ "${DRY_RUN}" -eq 1 ]; then
    dry "Would create ${tofu_plugin_cache_dir}"
    return 0
  fi

  info "Ensuring ${tofu_plugin_cache_dir} exists, as OpenTofu will not create it automatically"
  mkdir -p "${tofu_plugin_cache_dir}"
}

setup_neovim() {
  if ! command -v nvim >/dev/null 2>&1; then
    if [ "${DRY_RUN}" -eq 1 ]; then
      dry "nvim not currently installed; would sync Lazy plugins, Mason packages, and Tree-sitter parsers"
    else
      warn "Neovim not found; skipping Neovim plugin, Mason, and Tree-sitter setup."
    fi
    return 0
  fi

  if [ "${DRY_RUN}" -eq 1 ]; then
    info "Checking Neovim setup"
    dry "Would sync Neovim plugins via Lazy"
    dry "Would update Mason registry and sync (install/update/prune) configured language servers and linters"
    if command -v rustup >/dev/null 2>&1; then
      case "$(rustup component list --installed 2>/dev/null || true)" in
        *clippy*) ;;
        *) dry "Would install rustup clippy component" ;;
      esac
    fi
    dry "Would ensure non-bundled Tree-sitter parsers are installed"
    return 0
  fi

  info "Syncing Neovim plugins via Lazy"
  nvim --headless "+Lazy! sync" +qa

  info "Updating Mason registry and syncing language servers and linters"
  nvim --headless -c 'lua
    local ok_langs, langs = pcall(require, "custom.languages")
    local ok_reg, reg = pcall(require, "mason-registry")
    local ok_mlsp, mlsp = pcall(require, "mason-lspconfig")
    local ok_cmd, mcmd = pcall(require, "mason.api.command")
    local ok_async, async = pcall(require, "mason-core.async")
    if not (ok_langs and ok_reg and ok_mlsp and ok_cmd and ok_async) then
      return
    end
    mcmd.MasonUpdate()
    reg.refresh()
    local map = mlsp.get_mappings().lspconfig_to_package
    local want, seen, all_mapped = {}, {}, next(map) ~= nil
    for _, srv in ipairs(langs.language_servers or {}) do
      local pkg_name = map[srv]
      if pkg_name then
        if not seen[pkg_name] then
          seen[pkg_name] = true
          want[#want + 1] = pkg_name
        end
      else
        all_mapped = false
        io.stderr:write("Warning: no Mason package mapping for LSP server " .. srv .. "\n")
      end
    end
    for _, pkg_name in ipairs(langs.mason_linters or {}) do
      if not seen[pkg_name] then
        seen[pkg_name] = true
        want[#want + 1] = pkg_name
      end
    end
    local missing, outdated, to_install = {}, {}, {}
    for _, pkg_name in ipairs(want) do
      if not reg.is_installed(pkg_name) then
        missing[#missing + 1] = pkg_name
        to_install[#to_install + 1] = pkg_name
      else
        local ok_pkg, pkg = pcall(reg.get_package, pkg_name)
        if ok_pkg and pkg then
          local installed = pkg:get_installed_version()
          local ok_ver, latest = pcall(pkg.get_latest_version, pkg)
          if ok_ver and latest and installed ~= latest and pkg:is_installable({ version = latest }) then
            outdated[#outdated + 1] = installed
              and string.format("%s (%s -> %s)", pkg_name, installed, latest)
              or pkg_name
            to_install[#to_install + 1] = pkg_name
          end
        end
      end
    end
    if #missing > 0 then
      io.write("Installing missing Mason packages: " .. table.concat(missing, ", ") .. "\n")
    end
    if #outdated > 0 then
      io.write("Updating outdated Mason packages: " .. table.concat(outdated, ", ") .. "\n")
    end
    if #to_install > 0 then
      io.flush()
      mcmd.MasonInstall(to_install, { quiet = true })
    end
    if all_mapped then
      local stale_names, stale_pkgs = {}, {}
      for _, pkg_name in ipairs(reg.get_installed_package_names()) do
        if not seen[pkg_name] then
          local ok_pkg, pkg = pcall(reg.get_package, pkg_name)
          if ok_pkg and pkg then
            stale_names[#stale_names + 1] = pkg_name
            stale_pkgs[#stale_pkgs + 1] = pkg
          else
            io.stderr:write("Warning: skipping unknown installed Mason package " .. pkg_name .. "\n")
          end
        end
      end
      if #stale_pkgs > 0 then
        table.sort(stale_names)
        io.write("Pruning unconfigured Mason packages: " .. table.concat(stale_names, ", ") .. "\n")
        io.flush()
        async.run_blocking(function()
          local results = {
            async.wait_all(vim.tbl_map(function(pkg)
              return function()
                return async.wait(function(resolve)
                  pkg:uninstall({}, function(success, err)
                    resolve({ success, pkg.name, err })
                  end)
                end)
              end
            end, stale_pkgs)),
          }
          async.scheduler()
          local failed = false
          for _, res in ipairs(results) do
            if not res[1] then
              failed = true
              io.stderr:write("Failed to uninstall Mason package " .. res[2] .. ": " .. tostring(res[3]) .. "\n")
            end
          end
          if failed then
            vim.cmd("1cq")
          end
        end)
      end
    else
      io.stderr:write("Warning: skipping Mason pruning because not all language servers mapped to Mason packages.\n")
    end
  ' -c 'qa!'

  if command -v rustup >/dev/null 2>&1; then
    case "$(rustup component list --installed 2>/dev/null || true)" in
      *clippy*) ;;
      *)
        info "Installing rustup clippy component"
        rustup component add clippy
        ;;
    esac
  fi

  if command -v tree-sitter >/dev/null 2>&1; then
    info "Ensuring Tree-sitter parsers are installed"
    nvim --headless -c 'lua
      local ok_langs, langs = pcall(require, "custom.languages")
      local ok_util, util = pcall(require, "tree-sitter-manager.util")
      if not (ok_langs and ok_util) then
        return
      end
      local missing = {}
      for _, parser in ipairs(langs.treesitter_parsers or {}) do
        if not util.is_installed(parser) then
          missing[#missing + 1] = parser
        end
      end
      if #missing > 0 then
        io.write("Installing missing Tree-sitter parsers: " .. table.concat(missing, ", ") .. "\n")
        io.flush()
        vim.cmd("TSInstallSync " .. table.concat(missing, " "))
      end
    ' -c 'qa!'
  else
    warn "tree-sitter CLI not found on PATH; skipping non-bundled Tree-sitter parser installation."
  fi
}

setup_zsh() {
  if ! command -v zsh >/dev/null 2>&1; then
    if [ "${DRY_RUN}" -eq 1 ]; then
      dry "zsh not currently installed; would refresh completion cache and precompiled scripts"
    fi
    return 0
  fi
  if [ "${DRY_RUN}" -eq 1 ]; then
    info "Checking zsh setup"
    dry "Would refresh zsh completion cache and precompiled scripts"
    return 0
  fi
  _zdotdir="${CONFIG_DIR}/zsh"
  if [ ! -d "${_zdotdir}" ]; then
    return 0
  fi

  info "Refreshing zsh completion cache and precompiled scripts"
  ZDOTDIR="${_zdotdir}" zsh -c '
    fpath=("${ZDOTDIR}/functions" $fpath)
    autoload -Uz zsh-cache-completions zsh-precompile
    zsh-cache-completions
    zsh-precompile
  '
}

main() {
  detect_platform
  prepend_mise_shims

  if should_run links;    then link_dotfiles;       fi
  if should_run packages; then install_os_packages; fi
  if should_run mise;     then install_mise_tools;  fi
  if should_run fonts;    then install_fonts;       fi
  if should_run neovim;   then setup_neovim;        fi
  if should_run zsh;      then setup_zsh;           fi
  if should_run opentofu; then setup_opentofu;      fi

  if [ -z "${ONLY_STAGES}" ]; then
    _post_install="${DOTFILES_DIR}/post_install.${PLATFORM}.sh"
    if [ -x "${_post_install}" ]; then
      if [ "${DRY_RUN}" -eq 1 ]; then
        dry "Would run platform hook: ${_post_install}"
      else
        info "Running platform hook ${_post_install}"
        "${_post_install}"
      fi
    fi
  fi

  if [ "${DRY_RUN}" -eq 1 ]; then
    info "Dry run complete (no changes were made)."
  else
    info "Dotfiles installation complete."
  fi
}

main
