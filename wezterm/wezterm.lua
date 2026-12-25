local wezterm = require 'wezterm'
local config = wezterm.config_builder()

config.font = wezterm.font('IBM Plex Mono', {weight = 'Regular'})
config.font_size = 14.0

config.initial_cols = 200
config.initial_rows = 55

config.color_scheme = 'Moonfly (Gogh)'

config.audible_bell = 'Disabled'

config.scrollback_lines = 15000

-- Re-enable if I ever start using the remote-muxing features of WezTerm.
config.mux_enable_ssh_agent = false

-- Lua core lacks a "merge properties with object and return the new object" function.
local function merge(t1, t2)
  local newobj = {}
  for k, v in pairs(t1) do newobj[k] = v end
  for k, v in pairs(t2) do newobj[k] = v end
  return newobj
end

-- Always open new tabs in ${HOME}, vs. using OSC 7 to inherit the CWD.
local spawn_new_tab = {
  key = 't',
  action = wezterm.action.SpawnCommandInNewTab {
    cwd = wezterm.home_dir,
    domain = 'CurrentPaneDomain',
  },
}

local close_tab = {
  -- If we are in vim or nvim, map Cmd-w and Ctrl-Shift-w to close the current buffer
  -- In other contexts, it behaves as normal, and closes the current WezTerm tab
  key = 'w',
  action = wezterm.action_callback(function(window, pane)
    local process = pane:get_foreground_process_name()
    local basename = process and process:match('([^/\\]+)$')

    -- This explicitly does not detect nvimdiff / nvimdiff2 at the moment
    if basename == 'vim' or basename == 'nvim' then
      -- Just :bd, so we can't close unmodified buffers by accident
      pane:send_text('\x1b:bd\r')
    else
      -- Fallback to standard terminal behavior
      window:perform_action(wezterm.action.CloseCurrentTab { confirm = true }, pane)
    end
  end),
}

local apply_tab_title = wezterm.action_callback(function(window, _pane, line)
  -- `line` is nil on cancel (Ctrl-C, or Escape when empty) and "" on empty Enter (resets title).
  if line then
    window:active_tab():set_title(line)
  end
end)

local rename_tab = {
  key = 'i',
  action = wezterm.action_callback(function(window, pane)
    window:perform_action(
      wezterm.action.PromptInputLine {
        description = 'Rename tab (empty to reset)',
        initial_value = window:active_tab():get_title(),
        action = apply_tab_title,
      },
      pane
    )
  end),
}

local clear_scrollback = {
  key = 'k',
  action = wezterm.action.ClearScrollback 'ScrollbackAndViewport',
}

local is_windows = wezterm.target_triple:find('windows') ~= nil

if is_windows then
  local scoop_root = (os.getenv('SCOOP') or (wezterm.home_dir .. '/scoop')):gsub('[/\\]+$', '')
  local msys2_shell = scoop_root .. '/apps/msys2/current/msys2_shell.cmd'
  local msys2_ucrt64_zsh = { msys2_shell, '-defterm', '-here', '-no-start', '-ucrt64', '-shell', 'zsh' }

  config.default_prog = msys2_ucrt64_zsh
  config.launch_menu = {
    { label = 'MSYS2 UCRT64 (zsh)', args = msys2_ucrt64_zsh },
    { label = 'PowerShell', args = { 'powershell.exe', '-NoLogo' } },
  }
end

local function make_scrollback_default_path()
  local dir
  local created_dir
  if not is_windows then
    local ok, stdout = wezterm.run_child_process({ 'mktemp', '-d' })
    if ok and stdout then
      dir = stdout:gsub('[\r\n]+$', '')
      if dir ~= '' then
        created_dir = dir
      end
    end
  end
  if not dir or dir == '' then
    dir = (os.getenv('TMPDIR') or os.getenv('TEMP') or os.getenv('TMP') or '/tmp'):gsub('[/\\]+$', '')
  end
  return dir .. '/' .. os.date('scrollback-%Y%m%d-%H%M%S.txt'), created_dir
end

local function expand_home_prefix(path)
  if path:sub(1, 2) == '~/' then
    return wezterm.home_dir .. '/' .. path:sub(3)
  end
  return path
end

local function open_in_editor(window, pane, target_path)
  local args
  if is_windows then
    args = { os.getenv('VISUAL') or os.getenv('EDITOR') or 'nvim', target_path }
  else
    -- Run via login shell so GUI WezTerm inherits PATH and VISUAL/EDITOR from ~/.zshenv
    local shell = os.getenv('SHELL') or 'zsh'
    args = { shell, '-lc', 'exec "${VISUAL:-${EDITOR:-nvim}}" "$1"', '_', target_path }
  end
  window:perform_action(
    wezterm.action.SpawnCommandInNewTab {
      args = args,
      domain = 'CurrentPaneDomain',
    },
    pane
  )
end

local export_scrollback = {
  key = 'a',
  mods = 'CTRL|SHIFT',
  action = wezterm.action_callback(function(window, pane)
    local text = pane:get_logical_lines_as_text(pane:get_dimensions().scrollback_rows)
    local default_path, created_dir = make_scrollback_default_path()

    window:perform_action(
      wezterm.action.PromptInputLine {
        description = 'Export scrollback to file (opens in $VISUAL/$EDITOR)',
        initial_value = default_path,
        action = wezterm.action_callback(function(win, inner_pane, line)
          if not line or line == '' then
            if created_dir then os.remove(created_dir) end
            return
          end

          local target_path = expand_home_prefix(line)
          if created_dir and target_path:sub(1, #created_dir + 1) ~= created_dir .. '/' then
            os.remove(created_dir)
          end

          local f, err = io.open(target_path, 'w')
          if not f then
            if created_dir then os.remove(created_dir) end
            win:toast_notification('WezTerm', 'Failed to write ' .. target_path .. ': ' .. tostring(err), nil, 5000)
            return
          end

          f:write(text)
          if text ~= '' and text:sub(-1) ~= '\n' then
            f:write('\n')
          end
          f:close()

          open_in_editor(win, inner_pane, target_path)
        end),
      },
      pane
    )
  end),
}

local move_tab_left = wezterm.action.MoveTabRelative(-1)
local move_tab_right = wezterm.action.MoveTabRelative(1)

config.keys = {
  -- Basic tab management
  merge({ mods = 'SUPER' }, spawn_new_tab),
  merge({ mods = 'CTRL|SHIFT' }, spawn_new_tab),
  merge({ mods = 'SUPER' }, close_tab),
  merge({ mods = 'CTRL|SHIFT' }, close_tab),
  merge({ mods = 'SUPER' }, rename_tab),
  merge({ mods = 'CTRL|SHIFT' }, rename_tab),

  -- Clears the scrollback and viewport leaving the prompt line the new first line.
  merge({ mods = 'SUPER' }, clear_scrollback),
  merge({ mods = 'CTRL|SHIFT' }, clear_scrollback),

  -- Export entire scrollback buffer to a file (defaulting to a private mktemp dir) and open in $VISUAL/$EDITOR.
  export_scrollback,

  -- Move active tab left/right: Cmd-[ / Cmd-] on macOS, Ctrl-Shift-{ / Ctrl-Shift-} elsewhere.
  -- Punctuation is not shift-normalized by WezTerm, so mirror its default key permutation
  -- across shifted/unshifted representations for X11/Wayland/macOS/Windows consistency.
  -- NB: This is not overwriting how 'SUPER|SHIFT + [' aka 'SUPER + {' et al work on macOS.
  -- Those continue to switch tabs, instead of moving them.
  { key = '[', mods = 'SUPER', action = move_tab_left },
  { key = ']', mods = 'SUPER', action = move_tab_right },
  { key = '[', mods = 'CTRL|SHIFT', action = move_tab_left },
  { key = ']', mods = 'CTRL|SHIFT', action = move_tab_right },
  { key = '{', mods = 'CTRL', action = move_tab_left },
  { key = '}', mods = 'CTRL', action = move_tab_right },
}

return config
