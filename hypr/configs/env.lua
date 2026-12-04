-- Environment for a Wayland session on AMD Radeon 780M iGPU.
-- Additional hardware variables come from ~/.config/neko/hardware.lua and
-- ~/.config/environment.d/10-amd-igpu.conf.

local machine = require("configs.machine")
hl.env("NEKO_PATH", machine.neko)
local current_path = os.getenv("PATH") or "/usr/local/bin:/usr/bin"
if not (":" .. current_path .. ":"):find(":" .. machine.neko .. "/bin:", 1, true) then
  hl.env("PATH", machine.neko .. "/bin:" .. current_path)
end
hl.env("AQ_DRM_DEVICES", "/dev/dri/amd-igpu")
hl.env("LIBVA_DRIVER_NAME", "radeonsi")
hl.env("VDPAU_DRIVER", "radeonsi")
hl.env("AMD_VULKAN_ICD", "RADV")
hl.env("VK_DRIVER_FILES", "/usr/share/vulkan/icd.d/radeon_icd.json")
hl.env("__GLX_VENDOR_LIBRARY_NAME", "mesa")
hl.env("__EGL_VENDOR_LIBRARY_FILENAMES", "/usr/share/glvnd/egl_vendor.d/50_mesa.json")
hl.env("CLUTTER_BACKEND", "wayland")
hl.env("GDK_BACKEND", "wayland,x11")
hl.env("QT_AUTO_SCREEN_SCALE_FACTOR", "1")
hl.env("QT_QPA_PLATFORM", "wayland;xcb")
hl.env("QT_QPA_PLATFORMTHEME", "qt6ct")
hl.env("QT_WAYLAND_DISABLE_WINDOWDECORATION", "1")
hl.env("XDG_CURRENT_DESKTOP", "Hyprland")
hl.env("XDG_SESSION_DESKTOP", "Hyprland")
hl.env("XDG_SESSION_TYPE", "wayland")
hl.env("MOZ_ENABLE_WAYLAND", "1")
hl.env("ELECTRON_OZONE_PLATFORM_HINT", "auto")

-- The cursor GNOME's settings name, when there is one
local function gsetting(key)
  local handle = io.popen("gsettings get org.gnome.desktop.interface " .. key .. " 2>/dev/null")
  if not handle then return "" end
  local value = (handle:read("*a") or ""):gsub("'", ""):gsub("%s+$", "")
  handle:close()
  return value
end

local cursor_theme = gsetting("cursor-theme")
local cursor_size = gsetting("cursor-size")
if cursor_theme ~= "" then hl.env("XCURSOR_THEME", cursor_theme) end
hl.env("XCURSOR_SIZE", cursor_size ~= "" and cursor_size or "24")
