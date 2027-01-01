#!/usr/bin/env zsh
# Settings for all zsh instances (interactive and non-interactive)
#
# Load order reminder: zshenv, zprofile, zshrc, zlogin
# Global versions of each are evaluated before user dotfiles

# Block the OS (macOS in particular) from running /etc/zshrc or /etc/zprofile and mangling the PATH later on
# Ignores global rc files on other platforms as well, which may have similar behaviors
# Must stay outside emulate -L zsh functions so LOCAL_OPTIONS doesn't revert it
unsetopt GLOBAL_RCS

_zshenv_xdg() {
  emulate -L zsh
  setopt err_return no_unset pipe_fail

  # Always use XDG style, even on legacy platforms
  # Two sets of braces here to support stripping a trailing slash if present
  # This would only occur on a misconfigured platform, but this normalizes it
  typeset -gx XDG_CONFIG_HOME="${${XDG_CONFIG_HOME:-${HOME}/.config}%/}"
  typeset -gx XDG_DATA_HOME="${${XDG_DATA_HOME:-${HOME}/.local/share}%/}"
  # Not a standard, but helps maintain consistency across this config
  # (:h is "head," drops the trailing "share" and gives us typically ~/.local)
  typeset -gx XDG_LOCAL_HOME="${XDG_DATA_HOME:h}"
  # The following are defaults, but ensure everything is set on platforms that happen to be spotty in XDG support.
  typeset -gx XDG_CACHE_HOME="${${XDG_CACHE_HOME:-${HOME}/.cache}%/}"
  typeset -gx XDG_STATE_HOME="${${XDG_STATE_HOME:-${XDG_LOCAL_HOME}/state}%/}"
  # (Deliberately not setting XDG_RUNTIME_DIR, can't guarantee it has
  # the mandatory properties on systems that do not set it themselves.)

  # The only zsh file in $HOME is a symlink to this .zshenv
  # The symlink only needs to be followed on initial shell launch, subshells will inherit this.
  # Honor an inherited ZDOTDIR override unless it is unset or points directly at $HOME.
  local zdotdir="${${ZDOTDIR:-}%/}"
  if [[ -z "${zdotdir}" || "${zdotdir}" == "${HOME%/}" ]]; then
    zdotdir="${XDG_CONFIG_HOME}/zsh"
  fi
  typeset -gx ZDOTDIR="${zdotdir}"
}

_zshenv_core() {
  emulate -L zsh
  setopt err_return no_unset pipe_fail

  # Ensure path and PATH contain only unique entries
  typeset -gU path PATH

  # Core utility env variables
  typeset -gx EDITOR="nvim"
  typeset -gx VISUAL="${EDITOR}"
  typeset -gx PAGER="less"
  # less config equivalent to: "--shift 5 --no-init --clear-screen --RAW-CONTROL-CHARACTERS
  # --chop-long-lines --squeeze-blank-lines --quit-if-one-screen --hilite-search
  # --hilite-unread --tilde +--ignore-case"
  typeset -gx LESS="5XcRSsFgw~+i"
  typeset -gx LC_CTYPE="en_US.UTF-8"
  typeset -gx LANG="en_US.UTF-8"
}

_zshenv_macos() {
  emulate -L zsh
  setopt err_return no_unset pipe_fail

  [[ "${OSTYPE:-}" == darwin* ]] || return 0

  local macos_path_helper="/usr/libexec/path_helper"
  if [[ -x "${macos_path_helper}" ]]; then
    # Configure Apple's base system paths (including /etc/paths.d/).
    # Hide MANPATH so path_helper doesn't prepend /usr/share/man ahead of Homebrew/mise/XDG man pages.
    eval "$(unset MANPATH; command "${macos_path_helper}" -s)"
  fi

  # Prevent .DS_Store files in archives
  typeset -gx COPYFILE_DISABLE=true

  # Include brew bindir in PATH if it exists.
  # (HOMEBREW_PREFIX is used by .zshrc for completions as well)
  # Deliberately no support for non-standard Homebrew install locations
  # TODO: Migrate Homebrew setup out of this block if using it on another platform ever makes sense
  if [[ -x /opt/homebrew/bin/brew ]]; then
    typeset -gx HOMEBREW_PREFIX="/opt/homebrew"
    if [[ -d "${HOMEBREW_PREFIX}" ]]; then
      path=("${HOMEBREW_PREFIX}/bin" "${HOMEBREW_PREFIX}/sbin" $path)
      # Prefer keg-only Homebrew curl (modern OpenSSL with TLS 1.3 + PQ key exchange) over Apple's LibreSSL /usr/bin/curl
      if [[ -d "${HOMEBREW_PREFIX}/opt/curl/bin" ]]; then
        path=("${HOMEBREW_PREFIX}/opt/curl/bin" $path)
      fi
      typeset -gxi HOMEBREW_AUTO_UPDATE_SECS=43200 HOMEBREW_API_AUTO_UPDATE_SECS=300 HOMEBREW_CLEANUP_PERIODIC_FULL_DAYS=7
      typeset -gx HOMEBREW_NO_EMOJI="true" HOMEBREW_NO_ENV_HINTS="true"
    fi
  fi
}

_zshenv_msys2() {
  emulate -L zsh
  setopt err_return no_unset pipe_fail

  # MSYS2's zsh reports OSTYPE=cygwin (matching its Cygwin-derived runtime),
  # so also require MSYSTEM or /etc/msystem to distinguish MSYS2 from vanilla Cygwin.
  [[ "${OSTYPE:-}" == (msys*|cygwin*) && ( -n "${MSYSTEM:-}" || -r /etc/msystem ) ]] || return 0

  # Because GLOBAL_RCS is unset above, MSYS2's /etc/zprofile -> /etc/profile never runs.
  # Source /etc/msystem directly to populate MSYSTEM_PREFIX and toolchain metadata without
  # /etc/profile's login-only side effects (cd "$HOME", slow /etc/profile.d forks, etc.).
  # Also re-source if a native Win32 parent round-tripped MSYSTEM_PREFIX to a drive path
  # or if a subshell switched MSYSTEM (e.g. UCRT64 -> CLANG64).
  local expected_prefix="/${(L)MSYSTEM:-msys}"
  [[ "${expected_prefix}" == "/msys" ]] && expected_prefix="/usr"
  if [[ "${MSYSTEM_PREFIX:-}" != "${expected_prefix}" && -r /etc/msystem ]]; then
    emulate sh -c '. /etc/msystem; true'
  fi

  # Prepend MSYS2 subsystem and POSIX userland bin dirs if not already on PATH,
  # preserving priority order without disturbing an active venv or mise PATH in subshells.
  # Skip /bin when it is a mount alias of /usr/bin (standard MSYS2) so Win32 tools like
  # mise that deduplicate duplicate Windows directories don't drop /bin and cause subshells
  # to re-prepend it ahead of ${MSYSTEM_PREFIX}/bin and mise tool paths.
  local -a msys_dirs=()
  if [[ -n "${MSYSTEM_PREFIX:-}" && "${MSYSTEM_PREFIX}" != "/usr" && -d "${MSYSTEM_PREFIX}/bin" ]]; then
    msys_dirs+=("${MSYSTEM_PREFIX}/bin")
  fi
  msys_dirs+=(/usr/local/bin /usr/bin)
  if [[ -d /bin && ! /bin -ef /usr/bin ]]; then
    msys_dirs+=(/bin)
  fi

  local dir
  for dir in "${(@Oa)msys_dirs}"; do
    if [[ -d "${dir}" ]] && (( ! ${path[(Ie)${dir}]} )); then
      path=("${dir}" $path)
    fi
  done

  # Restore SHELL parity with /etc/profile (Windows doesn't set SHELL natively, and
  # native Win32 parents can round-trip it back with a drive path or .exe suffix).
  if [[ -z "${SHELL:-}" || "${SHELL}" == [A-Za-z]:[\\/]* ]]; then
    [[ -x /usr/bin/zsh ]] && typeset -gx SHELL="/usr/bin/zsh"
  elif [[ "${SHELL}" == *.exe ]]; then
    typeset -gx SHELL="${SHELL%.exe}"
  fi

  # Prefer the MSYS2 subsystem's UNIX compiler over MSVC cl.exe for native Windows
  # tools (e.g. mise's tree-sitter CLI / Rust cc crate) when CC/CXX are unset.
  if [[ -n "${MSYSTEM_PREFIX:-}" && "${MSYSTEM_PREFIX}" != "/usr" ]]; then
    if [[ -z "${CC:-}" ]]; then
      if [[ -x "${MSYSTEM_PREFIX}/bin/gcc" ]]; then
        typeset -gx CC="gcc"
      elif [[ -x "${MSYSTEM_PREFIX}/bin/clang" ]]; then
        typeset -gx CC="clang"
      fi
    fi
    if [[ -z "${CXX:-}" ]]; then
      if [[ -x "${MSYSTEM_PREFIX}/bin/g++" ]]; then
        typeset -gx CXX="g++"
      elif [[ -x "${MSYSTEM_PREFIX}/bin/clang++" ]]; then
        typeset -gx CXX="clang++"
      fi
    fi
  fi

  # MSYS2 auto-converts HOME and PATH from Windows env vars, but not XDG_* / ZDOTDIR.
  # Normalize incoming drive-letter paths (e.g. C:\Users\...) to POSIX form once at shell
  # entry so :h modifiers and colon-delimited PATH/MANPATH entries don't split on "C:";
  # msys-2.0.dll translates them back automatically when spawning native Win32 children.
  local -a cyg_vars=() cyg_vals=() posix_vals=()
  local var val drive
  for var in XDG_CONFIG_HOME XDG_DATA_HOME XDG_CACHE_HOME XDG_STATE_HOME ZDOTDIR; do
    val="${(P)var:-}"
    if [[ "${val}" == [A-Za-z]:[\\/]* ]]; then
      drive="${(L)val[1]}"
      if [[ -d "/${drive}" ]]; then
        # Fast path for standard MSYS2 /<drive> mounts (avoids forking cygpath)
        typeset -gx "${var}=/${drive}${val[3,-1]//\\//}"
      else
        cyg_vars+=("${var}")
        cyg_vals+=("${val}")
      fi
    fi
  done
  if (( ${#cyg_vars} > 0 )) && [[ -x /usr/bin/cygpath ]]; then
    posix_vals=("${(@f)$(/usr/bin/cygpath -u -f - <<< "${(F)cyg_vals}")}")
    if (( ${#posix_vals} == ${#cyg_vars} )); then
      local i
      for (( i = 1; i <= ${#cyg_vars}; i++ )); do
        typeset -gx "${cyg_vars[i]}=${posix_vals[i]}"
      done
    fi
  fi
}

_zshenv_init() {
  emulate -L zsh
  setopt err_return no_unset pipe_fail

  _zshenv_core
  _zshenv_macos
  _zshenv_msys2
  _zshenv_xdg

  # Initialize all language support.
  if [[ -f "${ZDOTDIR}/.devtools.zsh" ]]; then
    # shellcheck source=/dev/null
    source "${ZDOTDIR}/.devtools.zsh"
  fi
  # Miscellaneous utilities that aren't worth their own supporting file
  # (Includes cloud-related tools)
  if [[ -f "${ZDOTDIR}/.misctools.zsh" ]]; then
    # shellcheck source=/dev/null
    source "${ZDOTDIR}/.misctools.zsh"
  fi

  # Add XDG local bin and man paths if present
  # Last on purpose
  if [[ -d "${XDG_LOCAL_HOME}/bin" ]]; then
    path=("${XDG_LOCAL_HOME}/bin" $path)
  fi
  if [[ -d "${XDG_DATA_HOME}/man" ]]; then
    # Preserve trailing empty entry so man(1) still appends system and PATH-derived defaults
    case ":${MANPATH:-}:" in
      *":${XDG_DATA_HOME}/man:"*) ;;
      *) typeset -gx MANPATH="${XDG_DATA_HOME}/man:${MANPATH:-}" ;;
    esac
  fi
}

{
  _zshenv_init
} always {
  unfunction _zshenv_xdg _zshenv_core _zshenv_macos _zshenv_msys2 _zshenv_init 2>/dev/null
}
