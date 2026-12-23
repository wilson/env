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
