-- Windows 11-style Precision Touchpad gestures for Hyprland 0.57+.
-- 2-finger scroll (direction kept untouched), 2-finger tap (right-click),
-- 2-finger pinch (app zoom) and 3-finger tap (middle-click) pass through
-- natively via libinput/Wayland.

local machine = require("configs.machine")
local neko = "env NEKO_PATH=" .. machine.neko .. " PATH=" .. machine.neko .. "/bin:$PATH "

local last_focused_before_hide = {}

local function is_vicinae_open()
  local layers = hl.get_layers({ namespace = "^vicinae$" })
  if type(layers) ~= "table" then return false end
  for _, layer in ipairs(layers) do
    if layer.mapped then return true end
  end
  return false
end

local function hidden_workspace_name(ws_id)
  return "special:desktop_hide_" .. tostring(ws_id)
end

local function get_hidden_windows(ws_id)
  local target_name = hidden_workspace_name(ws_id)
  local found = {}
  for _, w in ipairs(hl.get_windows() or {}) do
    if w.mapped and w.workspace and w.workspace.name == target_name then
      table.insert(found, w)
    end
  end
  return found
end

local function restore_desktop(ws)
  if not ws or not ws.id then return false end
  local hidden = get_hidden_windows(ws.id)
  if #hidden == 0 then return false end

  local target_ws = tostring(ws.id)
  for _, w in ipairs(hidden) do
    hl.dispatch(hl.dsp.window.move({
      workspace = target_ws,
      follow = false,
      window = "address:" .. w.address,
    }))
  end

  local prev = last_focused_before_hide[ws.id]
  last_focused_before_hide[ws.id] = nil
  if prev then
    hl.dispatch(hl.dsp.focus({ window = "address:" .. prev }))
  elseif hidden[1] then
    hl.dispatch(hl.dsp.focus({ window = "address:" .. hidden[1].address }))
  end
  return true
end

local function show_desktop(ws)
  if not ws or not ws.id or ws.special then return false end
  local wins = hl.get_workspace_windows(ws) or {}
  local to_hide = {}
  for _, w in ipairs(wins) do
    if w.mapped and not w.pinned then
      table.insert(to_hide, w)
    end
  end
  if #to_hide == 0 then return false end

  local active = hl.get_active_window()
  if active and active.workspace and active.workspace.id == ws.id then
    last_focused_before_hide[ws.id] = active.address
  else
    last_focused_before_hide[ws.id] = to_hide[1].address
  end

  local hide_ws = hidden_workspace_name(ws.id)
  for _, w in ipairs(to_hide) do
    hl.dispatch(hl.dsp.window.move({
      workspace = hide_ws,
      follow = false,
      window = "address:" .. w.address,
    }))
  end
  return true
end

local function toggle_show_desktop()
  local ws = hl.get_active_workspace()
  if not ws then return end
  if not restore_desktop(ws) then
    show_desktop(ws)
  end
end

local function window_pos(w)
  local at = w and w.at
  if type(at) == "table" then
    return tonumber(at.x or at[1]) or 0, tonumber(at.y or at[2]) or 0
  end
  return 0, 0
end

local function cycle_windows(step)
  if is_vicinae_open() then return end

  local ws = hl.get_active_workspace()
  local local_wins = {}
  if ws then
    for _, w in ipairs(hl.get_workspace_windows(ws) or {}) do
      if w.mapped then table.insert(local_wins, w) end
    end
  end

  -- Multiple windows on the current workspace: cycle visually left/right (wrapping around).
  local pool = local_wins
  if #pool < 2 then
    -- Single (or zero) window on the current workspace: switch across open apps on normal workspaces.
    pool = {}
    for _, w in ipairs(hl.get_windows() or {}) do
      if w.mapped and w.workspace and not w.workspace.special then
        table.insert(pool, w)
      end
    end
  end
  if #pool < 2 then return end

  table.sort(pool, function(a, b)
    local wa = (a.workspace and a.workspace.id) or 0
    local wb = (b.workspace and b.workspace.id) or 0
    if wa ~= wb then return wa < wb end
    local ax, ay = window_pos(a)
    local bx, by = window_pos(b)
    if ax ~= bx then return ax < bx end
    if ay ~= by then return ay < by end
    return tostring(a.address) < tostring(b.address)
  end)

  local cur = hl.get_active_window()
  local cur_idx = 1
  if cur then
    for i, w in ipairs(pool) do
      if w.address == cur.address then
        cur_idx = i
        break
      end
    end
  end

  local next_idx = ((cur_idx - 1 + step) % #pool) + 1
  hl.dispatch(hl.dsp.focus({ window = "address:" .. pool[next_idx].address }))
  hl.dispatch(hl.dsp.window.bring_to_top())
end

local function swipe_gesture(fingers, direction, min_dist, handler)
  local dx, dy = 0, 0
  hl.gesture({
    fingers = fingers,
    direction = direction,
    action = {
      start = function()
        dx, dy = 0, 0
      end,
      update = function(ev)
        if ev and ev.delta then
          dx = dx + (ev.delta.x or 0)
          dy = dy + (ev.delta.y or 0)
        end
      end,
      finish = function(ev)
        if ev and ev.cancelled then return end
        if math.sqrt(dx * dx + dy * dy) < min_dist then return end
        handler()
      end,
    },
  })
end

local function pinch_gesture(fingers, direction, min_delta, handler)
  local max_delta = 0.0
  hl.gesture({
    fingers = fingers,
    direction = direction,
    action = {
      start = function(ev)
        max_delta = 0.0
        if ev and ev.scale then
          local d = math.abs(ev.scale - 1.0)
          if d > max_delta then max_delta = d end
        end
      end,
      update = function(ev)
        if ev and ev.scale then
          local d = math.abs(ev.scale - 1.0)
          if d > max_delta then max_delta = d end
        end
      end,
      finish = function(ev)
        if ev and ev.cancelled then return end
        if max_delta < min_delta then return end
        handler()
      end,
    },
  })
end

local function workspace_mapped_count(ws)
  if not ws then return 0 end
  local n = 0
  for _, w in ipairs(hl.get_workspace_windows(ws) or {}) do
    if w.mapped then n = n + 1 end
  end
  return n
end

local function set_window_small_preset(win)
  if not win then return end
  local mon = hl.get_active_monitor()
  local scale = (mon and mon.scale and mon.scale > 0) and mon.scale or 1.0
  local logical_w = (mon and mon.width) and (mon.width / scale) or 1920
  local logical_h = (mon and mon.height) and (mon.height / scale) or 1200
  local target_w = math.max(640, math.floor(logical_w * 0.80))
  local target_h = math.max(400, math.floor((logical_h - 36) * 0.82))
  if win.fullscreen and win.fullscreen > 0 then
    hl.dispatch(hl.dsp.window.fullscreen({ action = "unset" }))
  end
  hl.dispatch(hl.dsp.window.float({ action = "enable" }))
  hl.dispatch(hl.dsp.window.resize({ x = target_w, y = target_h, exact = true }))
  hl.dispatch(hl.dsp.window.center())
end

-- ---------------------------------------------------------------------------
-- 3-finger gestures (Windows 11 app/window management)
-- ---------------------------------------------------------------------------

-- 3-finger swipe UP: restore desktop if minimized, else open Task View (window switcher)
swipe_gesture(3, "up", 15, function()
  local ws = hl.get_active_workspace()
  if ws and restore_desktop(ws) then return end
  if not is_vicinae_open() then
    hl.exec_cmd("vicinae cmd launch wm:switch-windows")
  end
end)

-- 3-finger swipe DOWN: close Task View/launcher if open, else Show Desktop
swipe_gesture(3, "down", 15, function()
  if is_vicinae_open() then
    hl.exec_cmd("vicinae close")
    return
  end
  local ws = hl.get_active_workspace()
  if ws then show_desktop(ws) end
end)

-- 3-finger swipe LEFT / RIGHT: switch between open windows (natural direction)
swipe_gesture(3, "left", 15, function()
  cycle_windows(1)
end)

swipe_gesture(3, "right", 15, function()
  cycle_windows(-1)
end)

-- 3-finger pinch OUT (fingers spread apart; Hyprland calls scale > 1 "pinchin"/"zoomin"):
-- step UP presets (Small -> Full Tiled -> Fullscreen).
-- On a single-window workspace, Full Tiled is already the default tiled size so
-- spreading fingers promotes straight from Full Tiled -> Fullscreen; on multi-window
-- workspaces it steps Small -> Tiled split -> Maximized (Full Tiled) -> Fullscreen.
pinch_gesture(3, "pinchin", 0.06, function()
  local win = hl.get_active_window()
  if not win then return end
  local fs = win.fullscreen or 0
  if fs == 2 then return end

  local multi = workspace_mapped_count(win.workspace) > 1
  if win.floating then
    if fs > 0 then
      hl.dispatch(hl.dsp.window.fullscreen({ action = "unset" }))
    end
    hl.dispatch(hl.dsp.window.float({ action = "disable" }))
  elseif multi and fs == 0 then
    hl.dispatch(hl.dsp.window.fullscreen({ action = "set", mode = "maximized" }))
  else
    hl.dispatch(hl.dsp.window.fullscreen({ action = "set", mode = "fullscreen" }))
  end
end)

-- 3-finger pinch IN (fingers pinched together; Hyprland calls scale < 1 "pinchout"/"zoomout"):
-- step DOWN presets (Fullscreen -> Full Tiled -> Small).
pinch_gesture(3, "pinchout", 0.06, function()
  local win = hl.get_active_window()
  if not win then return end
  local fs = win.fullscreen or 0
  local multi = workspace_mapped_count(win.workspace) > 1

  if fs == 2 then
    if multi then
      hl.dispatch(hl.dsp.window.fullscreen({ action = "set", mode = "maximized" }))
    else
      hl.dispatch(hl.dsp.window.fullscreen({ action = "unset" }))
      if win.floating then
        hl.dispatch(hl.dsp.window.float({ action = "disable" }))
      end
    end
  elseif fs == 1 then
    hl.dispatch(hl.dsp.window.fullscreen({ action = "unset" }))
  elseif not win.floating then
    set_window_small_preset(win)
  else
    -- Already floating: ensure it is cleanly sized to the Small preset (never oversized)
    set_window_small_preset(win)
  end
end)

-- ---------------------------------------------------------------------------
-- 4-finger gestures (Windows 11 virtual desktops & Action Center)
-- ---------------------------------------------------------------------------

-- Keep workspaces 1..10 persistent so 4-finger m+1/m-1 swiping glides across
-- empty workspaces AND loops cleanly 10 <-> 1 without creating workspace 11+.
-- Mark workspace 1 as default, and normalize monitors on startup / hotplug /
-- clamshell disable so a secondary monitor (e.g. DP-1 connecting after eDP-1
-- claims persistent 1..10) never stays parked on invisible workspace 11+.
for i = 1, 10 do
  hl.workspace_rule({ workspace = tostring(i), persistent = true, default = (i == 1) })
end

local pending_timers = {}

local function normalize_workspaces(prefer_ws1)
  local ok_mons, mons = pcall(hl.get_monitors)
  if not ok_mons or not mons or #mons == 0 then return end

  local enabled = {}
  local used_active = {}
  for _, m in ipairs(mons) do
    if m and m.enabled ~= false then
      table.insert(enabled, m)
      local ws = m.active_workspace
      if ws and not ws.special and ws.id and ws.id >= 1 and ws.id <= 10 then
        used_active[ws.id] = true
      end
    end
  end
  if #enabled == 0 then return end

  -- Snapshot monitor ownership & window counts for workspaces 1..10
  local ws_info = {}
  local ok_ws, all_ws = pcall(hl.get_workspaces)
  if ok_ws and all_ws then
    for _, w in ipairs(all_ws) do
      if w and not w.special and w.id and w.id >= 1 and w.id <= 10 then
        ws_info[w.id] = {
          monitor = w.monitor and w.monitor.name or nil,
          windows = w.windows or 0,
        }
      end
    end
  end

  local ok_am, prev_mon = pcall(hl.get_active_monitor)
  local prev_mon_name = (ok_am and prev_mon and prev_mon.name) or nil
  local rescued_any = false

  -- Process monitors that already own workspaces in 1..10 before newly added monitors
  local order = {}
  for _, m in ipairs(enabled) do table.insert(order, m) end
  table.sort(order, function(a, b)
    local a_owns, b_owns = 0, 0
    for id = 1, 10 do
      local info = ws_info[id]
      if info and info.monitor == a.name then a_owns = a_owns + 1 end
      if info and info.monitor == b.name then b_owns = b_owns + 1 end
    end
    if a_owns ~= b_owns then return a_owns > b_owns end
    return (a.id or 0) < (b.id or 0)
  end)

  local function pick_free_ws(mon_name)
    -- 1. Prefer lowest unused workspace in 1..10 already owned by this monitor
    for id = 1, 10 do
      local info = ws_info[id]
      if not used_active[id] and info and info.monitor == mon_name then
        return id
      end
    end
    -- 2. Otherwise prefer lowest empty unused workspace in 1..10 (don't steal occupied ws)
    for id = 1, 10 do
      local info = ws_info[id]
      if not used_active[id] and (not info or info.windows == 0) then
        return id
      end
    end
    -- 3. Fallback: any unused workspace in 1..10
    for id = 1, 10 do
      if not used_active[id] then
        return id
      end
    end
    return 1
  end

  -- 1. Rescue any monitor stuck on a numbered workspace > 10 (e.g. 11 or 12)
  for _, m in ipairs(order) do
    local ws = m.active_workspace
    if ws and not ws.special and ws.id and ws.id > 10 then
      local target = pick_free_ws(m.name)
      used_active[target] = true

      -- Migrate any windows that raced onto workspace 11+ before normalization
      local ok_w, wins = pcall(hl.get_workspace_windows, ws.id)
      if ok_w and wins then
        for _, w in ipairs(wins) do
          if w and w.address then
            pcall(hl.dispatch, hl.dsp.window.move({
              workspace = tostring(target),
              window = "address:" .. w.address,
              follow = false,
            }))
          end
        end
      end

      -- Move target workspace onto monitor `m` if it currently lives on another monitor,
      -- then ALWAYS activate it on `m` (destroying empty ws 11+).
      if #enabled == 1 then
        pcall(hl.dispatch, hl.dsp.focus({ workspace = tostring(target) }))
      else
        local tw = hl.get_workspace(target)
        if tw and tw.monitor and tw.monitor.name ~= m.name then
          pcall(hl.dispatch, hl.dsp.workspace.move({
            workspace = tostring(target),
            monitor = m.name,
          }))
          tw = hl.get_workspace(target)
        end
        -- Unconditionally activate target workspace on monitor `m`
        local ok_sw = pcall(function()
          m:set_workspace(tw or tostring(target))
        end)
        if not ok_sw then
          pcall(hl.dispatch, hl.dsp.focus({ monitor = m.name }))
          pcall(hl.dispatch, hl.dsp.focus({ workspace = tostring(target) }))
        end
      end
      rescued_any = true
    end
  end

  -- 2. Default to workspace 1 at login (or when collapsing to a single monitor
  --    at startup with no open windows yet, e.g. eDP-1 disabled into clamshell).
  --    Never yank a user who already has windows open on workspaces 1..10.
  local ok_wins, all_wins = pcall(hl.get_windows)
  local win_count = (ok_wins and all_wins) and #all_wins or 0
  if prefer_ws1 and (win_count == 0 or rescued_any) then
    local cur = hl.get_active_workspace()
    if not cur or cur.special or not cur.id or cur.id ~= 1 then
      pcall(hl.dispatch, hl.dsp.focus({ workspace = "1" }))
    end
  elseif rescued_any and prev_mon_name then
    pcall(hl.dispatch, hl.dsp.focus({ monitor = prev_mon_name }))
  end
end

local function schedule_normalize(prefer_ws1, delay_ms)
  local t
  local ok, timer = pcall(hl.timer, function()
    if t then pending_timers[t] = nil end
    normalize_workspaces(prefer_ws1)
  end, { timeout = delay_ms, type = "oneshot" })
  if ok and timer then
    t = timer
    pending_timers[t] = true
  end
end

hl.on("hyprland.start", function()
  normalize_workspaces(true)
  schedule_normalize(true, 400)
  schedule_normalize(true, 1500)
end)

hl.on("monitor.added", function()
  normalize_workspaces(false)
  schedule_normalize(false, 200)
end)

hl.on("monitor.layout_changed", function()
  normalize_workspaces(false)
  schedule_normalize(false, 200)
end)

hl.on("monitor.removed", function()
  -- If collapsing to 1 monitor at boot (0 windows) or stranded on ws 11+, land on 1
  normalize_workspaces(true)
  schedule_normalize(true, 200)
end)

local function step_workspace(dir)
  if dir > 0 then
    hl.dispatch(hl.dsp.focus({ workspace = "m+1" }))
  else
    hl.dispatch(hl.dsp.focus({ workspace = "m-1" }))
  end
end

-- 4-finger swipe LEFT / RIGHT: switch workspaces 1..10 with clean wraparound (10 <-> 1)
-- Hyprland's built-in "workspace" swipe clamps at 1 and 10, so dispatch m+1/m-1 directly.
-- Natural direction: swipe left -> next (m+1: 10 -> 1), swipe right -> prev (m-1: 1 -> 10).
-- Supports both single flicks and continuous multi-workspace scrubbing without lifting.
do
  local dx, step_dx, moved = 0, 0, false
  local min_dist = 10
  local step_dist = 220

  hl.gesture({
    fingers = 4,
    direction = "horizontal",
    action = {
      start = function()
        dx, step_dx, moved = 0, 0, false
      end,
      update = function(ev)
        if not ev or not ev.delta then return end
        local d = ev.delta.x or 0
        dx = dx + d
        step_dx = step_dx + d
        while step_dx <= -step_dist do
          step_workspace(1)
          step_dx = step_dx + step_dist
          moved = true
        end
        while step_dx >= step_dist do
          step_workspace(-1)
          step_dx = step_dx - step_dist
          moved = true
        end
      end,
      finish = function(ev)
        if ev and ev.cancelled then return end
        if not moved and math.abs(dx) >= min_dist then
          if dx < 0 then
            step_workspace(1)
          else
            step_workspace(-1)
          end
        end
      end,
    },
  })
end

-- 4-finger swipe UP: restore desktop if minimized, else open Workspace Switcher
swipe_gesture(4, "up", 15, function()
  local ws = hl.get_active_workspace()
  if ws and restore_desktop(ws) then return end
  if not is_vicinae_open() then
    hl.exec_cmd("vicinae cmd launch wm:switch-workspaces")
  end
end)

-- 4-finger swipe DOWN: close launcher if open, else toggle neko Control Center (Action Center)
swipe_gesture(4, "down", 15, function()
  if is_vicinae_open() then
    hl.exec_cmd("vicinae close")
    return
  end
  hl.exec_cmd(neko .. "neko-shell -q neko.control-center toggle")
end)

-- 4-finger pinch IN: toggle Search / App Launcher (Vicinae)
pinch_gesture(4, "pinchin", 0.10, function()
  hl.exec_cmd("vicinae toggle")
end)

-- 4-finger pinch OUT: toggle Show Desktop / Restore Desktop
pinch_gesture(4, "pinchout", 0.10, function()
  toggle_show_desktop()
end)

-- ---------------------------------------------------------------------------
-- Native 1:1 finger-tracked gradual swipe plugin (neko-swipe)
-- Replaces the Lua 3-finger & 4-finger horizontal fallbacks above with
-- pixel-by-pixel finger-tracked sliding for BOTH open windows (3-finger) and
-- looping workspaces 1..10 (4-finger). If the plugin is ever absent or needs
-- a rebuild after a Hyprland upgrade, we skip loading any stale binary (avoiding
-- an ABI mismatch error popup and glibc NODELETE handle leak) so the Lua
-- fallbacks stay active until neko-swipe-plugin ensure rebuilds and loads it.
-- ---------------------------------------------------------------------------
do
  local function read_trimmed(path)
    local f = io.open(path, "r")
    if not f then return nil end
    local content = f:read("*a")
    f:close()
    if not content then return nil end
    return (content:gsub("^%s+", ""):gsub("%s+$", ""))
  end

  local function strip_patch(ver)
    if not ver then return nil end
    return ver:match("^(.*)%.") or ver
  end

  local function installed_hyprland_abi()
    local content = read_trimmed("/usr/include/hyprland/src/version.h")
    if not content then return nil end
    local commit = content:match('#define%s+GIT_COMMIT_HASH%s+"([^"]+)"')
    local aq = strip_patch(content:match('#define%s+AQUAMARINE_VERSION%s+"([^"]+)"'))
    local hu = strip_patch(content:match('#define%s+HYPRUTILS_VERSION%s+"([^"]+)"'))
    local hg = strip_patch(content:match('#define%s+HYPRGRAPHICS_VERSION%s+"([^"]+)"'))
    local hc = strip_patch(content:match('#define%s+HYPRCURSOR_VERSION%s+"([^"]+)"'))
    local hlg = strip_patch(content:match('#define%s+HYPRLANG_VERSION%s+"([^"]+)"'))
    if not (commit and aq and hu and hg and hc and hlg) then return nil end
    return string.format("%s_aq_%s_hu_%s_hg_%s_hc_%s_hlg_%s", commit, aq, hu, hg, hc, hlg)
  end

  -- IMPORTANT: hl.plugin.load() is declarative in Hyprland — CPluginSystem::updateConfigPlugins()
  -- unloads any config-loaded plugin omitted on a reload and immediately recurses into reload().
  -- Never guard hl.plugin.load() with an "is already loaded" check, or Hyprland will enter an
  -- infinite load/unload reload loop and stack-overflow into safe mode. When already loaded at
  -- the same path, updateConfigPlugins() is a fast no-op.
  local home = os.getenv("HOME") or ""
  if home ~= "" and hl.plugin and hl.plugin.load then
    local dir = home .. "/.local/lib/hyprland"
    local built_abi = read_trimmed(dir .. "/neko-swipe.abi")
    local expected_abi = installed_hyprland_abi()
    local swipe_plugin = read_trimmed(dir .. "/neko-swipe.path")
    if built_abi and expected_abi and built_abi == expected_abi and swipe_plugin and swipe_plugin ~= "" then
      local f = io.open(swipe_plugin, "r")
      if f then
        f:close()
        hl.plugin.load(swipe_plugin)
      end
    end
  end
end
