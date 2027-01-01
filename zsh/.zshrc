#!/usr/bin/env zsh
# Settings for interactive shells only
#
# Load order reminder: zshenv, zprofile, zshrc, zlogin
# Global versions of each are evaluated before user dotfiles

_zshrc_completions() {
  emulate -L zsh
  setopt err_return no_unset pipe_fail

  # Ensure fpath entries stay unique (Homebrew zsh already includes site-functions)
  typeset -gU fpath

  # Configure completion search paths before initializing compinit.
  # First add Homebrew or system completion locations if available.
  local dir
  if [[ -n "${HOMEBREW_PREFIX:-}" ]]; then
    local -a brew_completions=(
      "${HOMEBREW_PREFIX}/share/zsh/site-functions"
      "${HOMEBREW_PREFIX}/share/zsh-completions"
    )

    for dir in "${brew_completions[@]}"; do
      if [[ -d "${dir}" ]]; then
        fpath=("${dir}" $fpath)
      fi
    done
  else
    # Fallback to common system locations if Homebrew isn't available
    # TODO - Validate on latest FreeBSD
    local -a system_completions=(
      "/usr/local/share/zsh-completions"
      "/usr/local/share/zsh/site-functions"
      "/usr/share/zsh/site-functions"
      "/usr/share/zsh/vendor-completions"
    )
    if [[ -n "${MSYSTEM_PREFIX:-}" && "${MSYSTEM_PREFIX}" != "/usr" ]]; then
      system_completions=("${MSYSTEM_PREFIX}/share/zsh/site-functions" $system_completions)
    fi

    for dir in "${system_completions[@]}"; do
      if [[ -d "${dir}" ]]; then
        fpath=("${dir}" $fpath)
      fi
    done
  fi

  local fpath_local="${ZDOTDIR}/functions"
  local compdir_local="${ZDOTDIR}/completions"
  if [[ ! -f "${compdir_local}/.generated" ]]; then
    print -rlu2 -- "Shell completion cache not found. Run 'zsh-cache-completions' to generate it." ""
  fi
  # Prepend local function and cached completion dirs so they take precedence over system/brew paths
  fpath=("${fpath_local}" "${compdir_local}" $fpath)
  # Handle the dir being empty, match only local files, return just the filenames
  local -a local_funcs=("${fpath_local}"/*(N.:t))
  if (( ${#local_funcs} > 0 )); then
    autoload -Uz "${local_funcs[@]}"
  fi

  # Configure and initialize completion system
  zstyle ':completion:*:*:*:*:*files' ignored-patterns 'app.json'
  zstyle ':completion:*' completer _complete _ignored _prefix
  autoload -Uz compinit
  local zcompdump="${ZDOTDIR}/.zcompdump"
  # Skip compaudit/fpath rescan when .zcompdump is <24h old; zsh-cache-completions
  # removes .zcompdump* whenever cached completions change.
  local -a fresh_dump=("${zcompdump}"(Nmh-24))
  if (( ${#fresh_dump} > 0 )); then
    compinit -C -d "${zcompdump}"
  else
    compinit -d "${zcompdump}"
  fi
}

_zshrc_hooks() {
  emulate -L zsh
  setopt err_return no_unset pipe_fail

  # .devtools.zsh has already been loaded by .zshenv, just need to activate hooks
  autoload -Uz add-zsh-hook

  # uv
  if (( ${+commands[uv]} )); then
    add-zsh-hook chpwd uv-autoactivate
    uv-autoactivate || true # Run once when shell starts
  fi

  # mise (completions are cached separately via zsh-cache-completions)
  # Skip eager activation on MSYS2/Windows where spawning two Win32 mise.exe
  # processes adds ~230 ms to every tab launch; .zshenv already puts MISE_SHIMS_DIR
  # on PATH so mise-managed tools still resolve on demand.
  if [[ "${OSTYPE:-}" != (msys*|cygwin*) ]] && (( ${+commands[mise]} )); then
    # Isolate third-party generated activation code from our strict options
    () { emulate -L zsh; eval "$("${commands[mise]}" activate zsh)"; }
  fi
}

_zshrc_shell_state() {
  emulate -L zsh
  setopt err_return no_unset pipe_fail

  # Directory navigation (AUTO_CD is set outside emulate -L zsh scopes so LOCAL_OPTIONS doesn't revert it)
  # Explicitly NOT exported so subshells and third-party scripts never inherit CDPATH
  typeset -gU cdpath
  typeset -g +x CDPATH
  cdpath=(. "${HOME}")

  # Shell history config
  # Explicitly NOT exported, so a nested non-zsh shell like bash doesn't clobber the history
  # A lesson learned from https://github.com/stapelberg/configfiles
  typeset -g +x HISTFILE="${ZDOTDIR}/.zsh_history"

  # Load a lot of history, but save everything
  # TODO: Some kind of auto-archive to prevent it from ever getting this large?
  # This is just to avoid ever losing a log entry
  typeset -gx HISTSIZE=1000000
  typeset -gx SAVEHIST=10000000
}

_zshrc_zle() {
  emulate -L zsh
  setopt err_return no_unset pipe_fail

  # (These are near the end, in case something irritating above overrode them)
  # Set emacs keybindings; vi mode is missing too many vim motions, unfortunately
  bindkey -e
  # Unbind default Ctrl-S / Ctrl-Q behavior
  if [[ -t 0 ]]; then
    command stty stop undef start undef
  fi
  # Ctrl-S becomes the inverse of Ctrl-R
  bindkey '^S' history-incremental-search-forward

  # Configure line-editor in a portable way
  # .zshenv unsets GLOBAL_RCS, so no OS default will handle this
  zmodload zsh/terminfo 2>/dev/null || true
  typeset -gA key
  # Bind standard editing keys to appropriate terminfo entries
  local key_name cap_name widget_name
  if (( ${+terminfo} )); then
    local -A terminfo_keys=(
      Backspace kbs
      Delete kdch1
      Home khome
      End kend
      Up kcuu1
      Down kcud1
      ShiftTab kcbt
    )
    for key_name cap_name in "${(@kv)terminfo_keys}"; do
      if [[ -n "${terminfo[${cap_name}]:-}" ]]; then
        key[${key_name}]="${terminfo[${cap_name}]}"
      fi
    done
  fi
  # Map available keys to line-editor behaviors
  local -A key_widgets=(
    Backspace backward-delete-char
    Delete delete-char
    Home beginning-of-line
    End end-of-line
    Up up-line-or-search
    Down down-line-or-search
    ShiftTab reverse-menu-complete
  )
  for key_name widget_name in "${(@kv)key_widgets}"; do
    if [[ -n "${key[${key_name}]:-}" ]]; then
      bindkey "${key[${key_name}]}" "${widget_name}"
    fi
  done

  # Ensure terminal is in application mode when ZLE is active
  # Required for terminfo cursor/keypad strings to match actual terminal output
  # (Lack of this is why old vim ":!somecmd" subprocesses had terrible input handling)
  if (( ${+terminfo[smkx]} && ${+terminfo[rmkx]} )); then
    autoload -Uz add-zle-hook-widget
    # The explicit TTY redirect here bypasses the standard ZLE output tracker
    # Without this, it's possible to get the white-background `%` output from
    # zsh's PROMPT_SP feature during transitions, or at shell startup
    function enable_app_mode() {
      emulate -L zsh
      setopt err_return no_unset pipe_fail
      [[ -n "${TTY:-}" ]] && echoti smkx >"${TTY}" 2>/dev/null || true
    }
    function disable_app_mode() {
      emulate -L zsh
      setopt err_return no_unset pipe_fail
      [[ -n "${TTY:-}" ]] && echoti rmkx >"${TTY}" 2>/dev/null || true
    }

    # Convert to ZLE widgets to avoid conflict with the zle-line-init namespace
    zle -N enable_app_mode
    zle -N disable_app_mode

    # zsh's add-zle-hook-widget omits `emulate -L zsh` in its redefined function body and
    # calls `zstyle -g` (returning 1 when no hooks exist yet), tripping caller err_return
    emulate zsh -c '
      add-zle-hook-widget line-init enable_app_mode
      add-zle-hook-widget line-finish disable_app_mode
    '
  fi
}

_zshrc_prompt() {
  emulate -L zsh
  setopt err_return no_unset pipe_fail

  # Classic prompt with suffix of the final component of the working dir path
  typeset -gx PROMPT='%n@%m %1~ %# '

  # Restore the terminal title to the name of the shell by default.
  _set_term_title_precmd() {
    emulate -L zsh
    setopt err_return no_unset pipe_fail
    print -Pn "\e]0;${ZSH_NAME}\a"
  }

  # Set the title to the currently-executing command
  _set_term_title_preexec() {
    emulate -L zsh
    setopt err_return no_unset pipe_fail
    print -Pn "\e]0;${1:-}\a"
  }

  add-zsh-hook precmd _set_term_title_precmd
  add-zsh-hook preexec _set_term_title_preexec
}

_zshrc_init() {
  emulate -L zsh
  setopt err_return no_unset pipe_fail

  if [[ -z "${ZDOTDIR:-}" ]]; then
    print -rlu2 -- "Error: ZDOTDIR environment variable not configured. Aborting further .zshrc configuration." ""
    return 1
  fi

  _zshrc_completions
  # Load aliases. Functions are autoloaded by name
  if [[ -f "${ZDOTDIR}/.aliases.zsh" ]]; then
    # shellcheck source=/dev/null
    source "${ZDOTDIR}/.aliases.zsh"
  fi
  _zshrc_hooks
  _zshrc_shell_state
  _zshrc_zle
  _zshrc_prompt
}

{
  _zshrc_init
} always {
  unfunction \
    _zshrc_completions \
    _zshrc_hooks \
    _zshrc_shell_state \
    _zshrc_zle \
    _zshrc_prompt \
    _zshrc_init 2>/dev/null
} || return

# Persistent interactive shell options (must stay outside emulate -L zsh scopes)
setopt AUTO_CD
