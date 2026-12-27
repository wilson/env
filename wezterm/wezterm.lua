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

-- Allow TUIs that opt in (e.g. Neovim 0.13+, agy) to negotiate Kitty keyboard protocol.
config.enable_kitty_keyboard = true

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
    local normalized = basename and basename:lower():gsub('%.exe$', '')

    -- This explicitly does not detect nvimdiff / nvimdiff2 at the moment
    if normalized == 'vim' or normalized == 'nvim' then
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

local is_macos = wezterm.target_triple:find('darwin') ~= nil
local is_windows = wezterm.target_triple:find('windows') ~= nil

if is_windows then
  local scoop_root = (os.getenv('SCOOP') or (wezterm.home_dir .. '/scoop')):gsub('[/\\]+$', '')
  -- Invoke zsh via MSYS2's env.exe (which execs zsh directly) instead of msys2_shell.cmd
  -- so WezTerm never flashes a cmd.exe wrapper in the tab title and PowerShell tabs
  -- don't inherit MSYSTEM.
  local msys2_env = scoop_root .. '/apps/msys2/current/usr/bin/env.exe'
  local msys2_clang64_zsh = { msys2_env, 'MSYSTEM=CLANG64', 'CHERE_INVOKING=1', '/usr/bin/zsh', '-l' }

  config.default_prog = msys2_clang64_zsh
  config.launch_menu = {
    { label = 'MSYS2 CLANG64 (zsh)', args = msys2_clang64_zsh },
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
local prev_tab = wezterm.action.ActivateTabRelative(-1)
local next_tab = wezterm.action.ActivateTabRelative(1)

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

  -- Switch active tab left/right on non-macOS with Ctrl-Shift-{ / Ctrl-Shift-},
  -- mirroring macOS WezTerm's default Cmd-{ / Cmd-} (SUPER+SHIFT+[ / SUPER+{ / SUPER+SHIFT+{).
  -- Punctuation is not shift-normalized by WezTerm, so bind all three representations
  -- (Windows emits CTRL|SHIFT + '{'/'}', while other backends emit CTRL|SHIFT + '['/']' or CTRL + '{'/'}').
  { key = '[', mods = 'CTRL|SHIFT', action = prev_tab },
  { key = ']', mods = 'CTRL|SHIFT', action = next_tab },
  { key = '{', mods = 'CTRL',       action = prev_tab },
  { key = '}', mods = 'CTRL',       action = next_tab },
  { key = '{', mods = 'CTRL|SHIFT', action = prev_tab },
  { key = '}', mods = 'CTRL|SHIFT', action = next_tab },

  -- Move active tab left/right: Cmd-[ / Cmd-] on macOS (non-macOS uses WezTerm's
  -- built-in Ctrl-Shift-PageUp / Ctrl-Shift-PageDown since Ctrl-[ is ESC and Ctrl-] is Vim's tag jump).
  { key = '[', mods = 'SUPER', action = move_tab_left },
  { key = ']', mods = 'SUPER', action = move_tab_right },
}

if is_macos then
  -- macOS Brave Origin drops LaunchServices' cold-start URL event under `open <uri>`,
  -- while `open -b ... --args <uri>` is ignored once the app is already running.
  -- Pass the URI via `--args` only on cold start; otherwise (or if Brave Origin isn't
  -- installed) fall through to WezTerm's built-in `/usr/bin/open <uri>`.
  wezterm.on('open-uri', function(_window, _pane, uri)
    if type(uri) ~= 'string' or not uri:match('^[Hh][Tt][Tt][Pp][Ss]?://[^%c%s]') or uri:find('[%z%c]') then
      return nil
    end
    if not wezterm.run_child_process({ '/usr/bin/pgrep', '-xq', 'Brave Origin' }) then
      if wezterm.run_child_process({ '/usr/bin/open', '-b', 'com.brave.Browser.origin', '--args', uri }) then
        return false
      end
    end
  end)
end

if is_windows then
  -- Windows ConPTY strips Shift from Shift+Enter before VT-mode TUIs see it;
  -- emit LF (Ctrl-J) to insert a newline in prompt editors without breaking zsh or nvim.
  table.insert(config.keys, { key = 'Enter', mods = 'SHIFT', action = wezterm.action.SendString('\n') })
end

return config
