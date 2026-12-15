#!/usr/bin/env zsh
# Development tool configuration for zsh
# This file is sourced by .zshenv
# NOTE: Relies on `HOMEBREW_PREFIX` being set by .zshenv to indicate Homebrew support on the current platform

_zshenv_devtools() {
  emulate -L zsh
  setopt err_return no_unset pipe_fail

  # Mise shims dir isn't exported to the PATH by default
  typeset -gx MISE_SHIMS_DIR="${XDG_DATA_HOME}/mise/shims"
  if [[ -d "${MISE_SHIMS_DIR}" ]]; then
    path=("${MISE_SHIMS_DIR}" $path)
  fi

  # XDG relocation for Rust tools
  typeset -gx CARGO_HOME="${XDG_DATA_HOME}/cargo"
  typeset -gx RUSTUP_HOME="${XDG_DATA_HOME}/rustup"

  # Cargo PATH setup
  local cargo_bin_dir="${CARGO_HOME}/bin"
  if [[ -d "${cargo_bin_dir}" ]]; then
    path=("${cargo_bin_dir}" $path)
  fi

  # Volta Environment Setup
  typeset -gx VOLTA_HOME="${XDG_CONFIG_HOME}/volta"
  if [[ -d "${VOLTA_HOME}" ]]; then
    path=("${VOLTA_HOME}/bin" $path)
  else
    if (( ${+commands[volta]} )); then
      print -rlu2 -- "Volta is installed, but VOLTA_HOME dir was not found at ${VOLTA_HOME}" ""
    fi
  fi

  # Overkill Ruby PATH precision.
  # Only proceed if we have Homebrew and its Ruby isn't already first in PATH
  if [[ -n "${HOMEBREW_PREFIX:-}" ]]; then
    # Expected Ruby binary directory
    local ruby_bin_dir="${HOMEBREW_PREFIX}/opt/ruby/bin"

    if [[ -x "${ruby_bin_dir}/ruby" ]]; then
      # Set Ruby development flags
      typeset -gx LDFLAGS="-L${HOMEBREW_PREFIX}/opt/ruby/lib"
      typeset -gx CPPFLAGS="-I${HOMEBREW_PREFIX}/opt/ruby/include"
      typeset -gx PKG_CONFIG_PATH="${HOMEBREW_PREFIX}/opt/ruby/lib/pkgconfig"

      # Only perform expensive setup if the PATH was actually wrong.
      if [[ ! "${commands[ruby]:-}" -ef "${ruby_bin_dir}/ruby" ]]; then
        local ruby_version=""
        # Get user gems based on Ruby version
        if ruby_version="$(command "${ruby_bin_dir}/ruby" -e 'puts Gem.ruby_version' 2>/dev/null)"; then
          local user_gems_bin="${XDG_DATA_HOME}/gem/ruby/${ruby_version}/bin"
          # Set GEM_HOME to user directory
          typeset -gx GEM_HOME="${XDG_DATA_HOME}/gem/ruby/${ruby_version}"

          # Find system gems directory
          local latest_system_gems_dir=""
          if [[ -d "${HOMEBREW_PREFIX}/lib/ruby/gems" ]]; then
            latest_system_gems_dir="$(command find "${HOMEBREW_PREFIX}/lib/ruby/gems" -maxdepth 1 -type d 2>/dev/null | command sort -V | command tail -n 1)"
          fi

          # Force Ruby paths to the very beginning of PATH
          if [[ -n "${latest_system_gems_dir}" ]]; then
            local system_gems_bin="${latest_system_gems_dir}/bin"
            path=("${ruby_bin_dir}" "${user_gems_bin}" "${system_gems_bin}" $path)
          else
            path=("${ruby_bin_dir}" "${user_gems_bin}" $path)
          fi
        else
          print -rlu2 -- "Unable to determine Ruby version, aborting Ruby/RubyGems PATH setup" ""
        fi
      fi
    fi
  fi

  if (( ${+commands[ri]} )); then
    typeset -gx RI='-f ansi --no-gems'
  fi

  # Find latest Python installation using zsh's numeric glob sorting
  # (This is not an autoload function because we need it in non-interactive contexts)
  find-latest-python() {
    emulate -L zsh
    setopt err_return no_unset pipe_fail

    local uv_python_base="${HOME}/.local/share/uv/python"
    [[ -d "${uv_python_base}" ]] || return 0
    # (N: nullglob, /: real directories only, n: numeric sort like sort -V)
    local -a py_dirs=("${uv_python_base}"/cpython-*(N/n))
    if (( ${#py_dirs} > 0 )); then
      print -r -- "${py_dirs[-1]}"
    fi
  }

  # UV Python setup
  local uv_python_version_dir=""
  uv_python_version_dir="$(find-latest-python)"
  if [[ -n "${uv_python_version_dir}" && -x "${uv_python_version_dir}/bin/python3" ]]; then
    path=("${uv_python_version_dir}/bin" $path)
  fi

  # Add dotnet tools if present
  # TODO - Can this be moved to XDG_CONFIG_HOME?
  local dotnet_local_path="${HOME}/.dotnet/tools"
  if [[ -d "${dotnet_local_path}" ]]; then
    path=("${dotnet_local_path}" $path)
  fi
  local dotnet_shared_path="/usr/local/share/dotnet"
  if [[ -d "${dotnet_shared_path}" ]]; then
    path=("${dotnet_shared_path}" $path)
  fi

  # Java setup - will use Java 11 if available, otherwise latest
  unset JAVA_HOME
  local java_home_util="/usr/libexec/java_home"
  # Skip invoking java_home if no macOS JVM bundles exist (avoids two forks per shell launch)
  local -a jvms=(
    /Library/Java/JavaVirtualMachines/*(N)
    "${HOME}/Library/Java/JavaVirtualMachines"/*(N)
    /System/Library/Java/JavaVirtualMachines/*(N)
  )
  if (( ${#jvms} > 0 )) && [[ -x "${java_home_util}" ]]; then
    # Try Java 11 first, fall back to latest if not found
    local detected_java_home=""
    detected_java_home="$(command "${java_home_util}" -F -v 11 2>/dev/null || command "${java_home_util}" 2>/dev/null || true)"
    # Add to PATH only if Java is actually installed
    if [[ -n "${detected_java_home}" && -d "${detected_java_home}" ]]; then
      typeset -gx JAVA_HOME="${detected_java_home}"
      path=("${JAVA_HOME}/bin" $path)
    fi
  fi
}

{
  _zshenv_devtools
} always {
  unfunction _zshenv_devtools 2>/dev/null
}
