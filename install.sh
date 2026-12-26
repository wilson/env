#!/bin/sh
# Idempotent cross-platform dotfiles bootstrapper.
# Links configuration directories, installs core packages & mise tools,
# bootstraps Neovim (vim.pack, Tree-sitter), installs IBM Plex Mono,
# and updates cached zsh completions.
set -eu

DOTFILES_DIR="${DOTFILES_DIR:-${HOME}/.dotfiles}"
CONFIG_DIR="${XDG_CONFIG_HOME:-${HOME}/.config}"
CONFIG_DIR="${CONFIG_DIR%/}"
DATA_DIR="${XDG_DATA_HOME:-${HOME}/.local/share}"
DATA_DIR="${DATA_DIR%/}"
XDG_CONFIG_HOME="${CONFIG_DIR}"
XDG_DATA_HOME="${DATA_DIR}"
export XDG_CONFIG_HOME XDG_DATA_HOME

IBM_PLEX_REPO="https://github.com/IBM/plex"

ALL_STAGES="links packages mise fonts neovim zsh"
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
    Linux*)   PLATFORM="Linux";   PLATFORM_DIR="linux" ;;
    Darwin*)  PLATFORM="Darwin";  PLATFORM_DIR="darwin" ;;
    FreeBSD*) PLATFORM="FreeBSD"; PLATFORM_DIR="freebsd" ;;
    *)
      case "${MSYSTEM:-}" in
        UCRT64|CLANG64|CLANGARM64)
          PLATFORM="MSYS2"
          PLATFORM_DIR="windows"
          ;;
        *)
          PLATFORM="Unknown"
          PLATFORM_DIR=""
          ;;
      esac
      ;;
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

configure_msys2_toolchain() {
  if [ "${PLATFORM}" != "MSYS2" ]; then
    return 0
  fi
  # Native Windows tools (e.g. mise's tree-sitter CLI) default to MSVC cl.exe
  # unless CC/CXX point at the MSYS2 subsystem's UNIX compiler.
  if [ -z "${CC:-}" ]; then
    if command -v gcc >/dev/null 2>&1; then
      CC="gcc"
      export CC
    elif command -v clang >/dev/null 2>&1; then
      CC="clang"
      export CC
    fi
  fi
  if [ -z "${CXX:-}" ]; then
    if command -v g++ >/dev/null 2>&1; then
      CXX="g++"
      export CXX
    elif command -v clang++ >/dev/null 2>&1; then
      CXX="clang++"
      export CXX
    fi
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
      home|scripts|ssh) continue ;;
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

  # Keep ~/.ssh as a real 0700 directory outside git; symlink only ~/.ssh/config.
  if [ -f "${DOTFILES_DIR}/ssh/config" ]; then
    _ssh_dir="${HOME}/.ssh"
    if [ -L "${_ssh_dir}" ]; then
      warn "${_ssh_dir} is a symlink; skipping ~/.ssh/config setup (convert ${_ssh_dir} to a real 0700 directory first)."
    else
      if [ "${DRY_RUN}" -eq 1 ]; then
        if [ ! -d "${_ssh_dir}" ]; then
          dry "Would create ${_ssh_dir} (mode 0700)"
        fi
        dry "Would ensure mode 0700 on ${_ssh_dir} and mode 0600 on ${DOTFILES_DIR}/ssh/config"
      else
        mkdir -p "${_ssh_dir}"
        chmod 700 "${_ssh_dir}"
        chmod 600 "${DOTFILES_DIR}/ssh/config"
      fi
      link_target "${DOTFILES_DIR}/ssh/config" "${_ssh_dir}/config"
    fi
  fi
}

brew_ensure_cask() {
  _cask="${1}"
  _app_path="${2:-}"
  if [ -n "${_app_path}" ] && [ -e "${_app_path}" ]; then
    return 0
  fi
  if brew list --cask "${_cask}" >/dev/null 2>&1; then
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
        printf 'Error: Homebrew (brew) was not found on PATH.\n' >&2
        printf 'Install it from https://brew.sh (or ensure brew is on PATH) and re-run install.sh.\n' >&2
        exit 1
      fi

      HOMEBREW_NO_ENV_HINTS=1
      HOMEBREW_NO_INSTALL_CLEANUP=1
      export HOMEBREW_NO_ENV_HINTS HOMEBREW_NO_INSTALL_CLEANUP

      _installed_formulae="$(brew list --formula -1 2>/dev/null || true)"
      _missing_formulae=""
      for _formula in git zsh neovim mise wget2 curl openssh rsync luacheck btop; do
        case "
${_installed_formulae}
" in
          *"
${_formula}
"*) ;;
          *) _missing_formulae="${_missing_formulae} ${_formula}" ;;
        esac
      done
      if [ -n "${_missing_formulae}" ]; then
        if [ "${DRY_RUN}" -eq 1 ]; then
          dry "Would install Homebrew formulae:${_missing_formulae}"
        else
          info "Installing missing Homebrew formulae:${_missing_formulae}"
          # shellcheck disable=SC2086
          brew install ${_missing_formulae}
        fi
      fi

      brew_ensure_cask neovide-app "/Applications/Neovide.app"
      brew_ensure_cask wezterm@nightly "/Applications/WezTerm.app"
      ;;

    FreeBSD)
      if ! command -v pkg >/dev/null 2>&1; then
        warn "FreeBSD pkg not found; skipping OS package check."
        return 0
      fi
      _missing_pkgs=""
      # Include ripgrep/jq/shellcheck/node/ruby via pkg where aqua/mise lack FreeBSD binaries
      for _pkg in git zsh neovim wget2 curl rsync luacheck btop ripgrep jq shellcheck node ruby; do
        if ! pkg info -e "${_pkg}" >/dev/null 2>&1; then
          _missing_pkgs="${_missing_pkgs} ${_pkg}"
        fi
      done
      if ! command -v mise >/dev/null 2>&1; then
        _missing_pkgs="${_missing_pkgs} mise"
      fi
      if [ -n "${_missing_pkgs}" ]; then
        warn "Missing FreeBSD packages; install as root with:"
        printf '  pkg install -y%s\n' "${_missing_pkgs}" >&2
      fi
      ;;

    Linux)
      if [ -f /etc/NIXOS ]; then
        if [ -z "${NIX_LD:-}" ] && [ ! -e /run/current-system/sw/share/nix-ld/lib/ld.so ]; then
          printf 'Error: nix-ld is not enabled on this NixOS host.\n' >&2
          printf 'Set programs.nix-ld.enable = true in NixOS so mise and uv prebuilt binaries can execute.\n' >&2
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
      _missing_msys=""
      for _tool in git zsh nvim curl make rsync mise cc; do
        if ! command -v "${_tool}" >/dev/null 2>&1; then
          _missing_msys="${_missing_msys} ${_tool}"
        fi
      done
      if [ -n "${_missing_msys}" ]; then
        warn "Missing Windows/MSYS2 base tools:${_missing_msys} (run scripts/windows/bootstrap.ps1 from PowerShell)."
      fi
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
    MSYS2)
      _win_font_helper="${DOTFILES_DIR}/scripts/windows/install-fonts.ps1"
      if ! command -v powershell.exe >/dev/null 2>&1 || [ ! -f "${_win_font_helper}" ]; then
        warn "Windows font helper unavailable; skipping IBM Plex Mono font installation."
        return 0
      fi
      _win_font_helper_path="$(cygpath -w -- "${_win_font_helper}")"
      if powershell.exe -NoProfile -NonInteractive -ExecutionPolicy Bypass \
          -File "${_win_font_helper_path}" -Check >/dev/null 2>&1; then
        return 0
      fi
      if [ -n "${LOCALAPPDATA:-}" ] && command -v cygpath >/dev/null 2>&1; then
        _font_dir="$(cygpath -u -- "${LOCALAPPDATA}")/Microsoft/Windows/Fonts"
      else
        _font_dir="${HOME}/AppData/Local/Microsoft/Windows/Fonts"
      fi
      ;;
    *)
      return 0
      ;;
  esac

  if [ "${PLATFORM}" != "MSYS2" ] && ! command -v unzip >/dev/null 2>&1; then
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

  if [ "${PLATFORM}" = "MSYS2" ]; then
    _win_archive="$(cygpath -w -- "${_archive}")"
    if ! powershell.exe -NoProfile -NonInteractive -ExecutionPolicy Bypass \
        -File "${_win_font_helper_path}" -ArchivePath "${_win_archive}"; then
      rm -rf "${_tmp_dir}"
      return 1
    fi
    rm -rf "${_tmp_dir}"
    return 0
  fi

  mkdir -p "${_font_dir}"
  unzip -q -j -o "${_archive}" "ibm-plex-mono/fonts/complete/otf/*.otf" -d "${_font_dir}"
  rm -rf "${_tmp_dir}"

  if [ "${PLATFORM}" != "Darwin" ] && command -v fc-cache >/dev/null 2>&1; then
    fc-cache -f "${_font_dir}" >/dev/null 2>&1 || true
  fi
}

install_mise_tools() {
  _tofu_plugin_cache_dir="${HOME}/.cache/opentofu/plugin-cache"

  if ! command -v mise >/dev/null 2>&1; then
    if [ "${DRY_RUN}" -eq 1 ]; then
      dry "mise not currently installed; would run 'mise install', 'mise upgrade', and 'mise prune' after OS packages"
      if [ ! -d "${_tofu_plugin_cache_dir}" ]; then
        dry "Would create ${_tofu_plugin_cache_dir} for OpenTofu"
      fi
    else
      warn "mise not found; skipping mise tool installation."
    fi
    return 0
  fi

  if [ "${DRY_RUN}" -eq 1 ]; then
    info "Previewing mise tools under ${DOTFILES_DIR}/mise"
    # Read DOTFILES_DIR/mise directly so dry-run works even before symlinks exist.
    MISE_CONFIG_DIR="${DOTFILES_DIR}/mise" mise -C "${HOME}" install --dry-run
    MISE_CONFIG_DIR="${DOTFILES_DIR}/mise" mise -C "${HOME}" upgrade --global --dry-run
    MISE_CONFIG_DIR="${DOTFILES_DIR}/mise" mise -C "${HOME}" prune --dry-run
    if [ ! -d "${_tofu_plugin_cache_dir}" ]; then
      dry "Would create ${_tofu_plugin_cache_dir} for OpenTofu"
    fi
    return 0
  fi

  info "Installing, upgrading, and pruning tools configured under ${CONFIG_DIR}/mise via mise"
  mise -C "${HOME}" install
  mise -C "${HOME}" upgrade --global --prune
  mise -C "${HOME}" prune --yes
  prepend_mise_shims

  if command -v tofu >/dev/null 2>&1 && [ ! -d "${_tofu_plugin_cache_dir}" ]; then
    info "Creating ${_tofu_plugin_cache_dir} (OpenTofu will not create it automatically)"
    mkdir -p "${_tofu_plugin_cache_dir}"
  fi
}

setup_neovim() {
  if ! command -v nvim >/dev/null 2>&1; then
    if [ "${DRY_RUN}" -eq 1 ]; then
      dry "nvim not currently installed; would sync Neovim plugins (vim.pack) and Tree-sitter parsers"
    else
      warn "Neovim not found; skipping Neovim plugin and Tree-sitter setup."
    fi
    return 0
  fi

  if [ "${DRY_RUN}" -eq 1 ]; then
    info "Checking Neovim setup"
    dry "Would install, update, and prune Neovim plugins via vim.pack"
    if command -v rustup >/dev/null 2>&1; then
      case "$(rustup component list --installed 2>/dev/null || true)" in
        *clippy*) ;;
        *) dry "Would install rustup clippy component" ;;
      esac
    fi
    dry "Would ensure non-bundled Tree-sitter parsers are installed"
    return 0
  fi

  info "Installing, updating, and pruning Neovim plugins via vim.pack"
  nvim --headless -c 'lua
    local inactive = {}
    for _, plug in ipairs(vim.pack.get(nil, { info = false })) do
      if not plug.active then
        inactive[#inactive + 1] = plug.spec.name
      end
    end
    if #inactive > 0 then
      io.write("Removing inactive Neovim plugins: " .. table.concat(inactive, ", ") .. "\n")
      io.flush()
      vim.pack.del(inactive)
    end
    vim.pack.update(nil, { force = true })
  ' -c 'qa!'
  printf '\n'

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
    info "Ensuring Tree-sitter parsers and queries are up to date"
    nvim --headless -c 'lua
      local ok_langs, langs = pcall(require, "custom.languages")
      local ok_cfg, cfg = pcall(require, "tree-sitter-manager.config")
      local ok_util, util = pcall(require, "tree-sitter-manager.util")
      if not (ok_langs and ok_cfg and ok_util) then
        return
      end

      -- Re-point query symlinks that target an older tree-sitter-manager.nvim location
      local query_dir = cfg.cfg.query_dir
      if query_dir and vim.uv.fs_stat(query_dir) then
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
          io.write("Repaired Tree-sitter query symlinks: " .. table.concat(relinked, ", ") .. "\n")
          io.flush()
        end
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

report_platform_scripts() {
  if [ -z "${PLATFORM_DIR}" ]; then
    return 0
  fi
  _scripts_dir="${DOTFILES_DIR}/scripts/${PLATFORM_DIR}"
  if [ ! -d "${_scripts_dir}" ]; then
    return 0
  fi
  _found=0
  for _script in "${_scripts_dir}"/*; do
    if [ -f "${_script}" ] && [ -x "${_script}" ]; then
      if [ "${_found}" -eq 0 ]; then
        info "Optional ${PLATFORM} scripts available (not run automatically):"
        _found=1
      fi
      printf '  %s\n' "${_script#"${DOTFILES_DIR}/"}"
    fi
  done
}

main() {
  detect_platform
  prepend_mise_shims
  configure_msys2_toolchain

  if should_run links;    then link_dotfiles;       fi
  if should_run packages; then install_os_packages; fi
  if should_run mise;     then install_mise_tools;  fi
  if should_run fonts;    then install_fonts;       fi
  if should_run neovim;   then setup_neovim;        fi
  if should_run zsh;      then setup_zsh;           fi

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

  if [ -z "${ONLY_STAGES}" ]; then
    report_platform_scripts
  fi
}

main
