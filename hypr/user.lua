-- Your own Hyprland settings. install.sh creates this file once and never
-- touches it again; it's loaded last, so anything here wins over neko's config.
--
-- Examples:
--   hl.monitor({ output = "eDP-1", mode = "2880x1800@60", position = "auto", scale = "1.5" })
--   hl.bind("SUPER + B", hl.dsp.exec_cmd("firefox"), { description = "Browser" })
--   hl.window_rule({ name = "my-firefox", match = { class = "^(firefox)$" }, opacity = "0.95 0.95" })
--   hl.on("hyprland.start", function() hl.exec_cmd("syncthing") end)

-- Include Flatpak application/icon exports in Hyprland & child shells
local xdg_data_dirs = os.getenv("XDG_DATA_DIRS") or "/usr/local/share:/usr/share"
local flatpak_user = "/home/evie/.local/share/flatpak/exports/share"
local flatpak_sys = "/var/lib/flatpak/exports/share"
if not (":" .. xdg_data_dirs .. ":"):find(":" .. flatpak_sys .. ":", 1, true) then
  xdg_data_dirs = flatpak_sys .. ":" .. xdg_data_dirs
end
if not (":" .. xdg_data_dirs .. ":"):find(":" .. flatpak_user .. ":", 1, true) then
  xdg_data_dirs = flatpak_user .. ":" .. xdg_data_dirs
end
hl.env("XDG_DATA_DIRS", xdg_data_dirs)

-- Keep display awake (no screensaver/lock) while playing Roblox (Sober) fullscreen
hl.window_rule({
  name = "user-sober-idle-inhibit",
  match = { class = "^(org\\.vinegarhq\\.Sober)$" },
  idle_inhibit = "fullscreen",
})
