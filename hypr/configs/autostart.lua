-- At login: hand the session's environment to systemd and the portals, then
-- start neko. neko brings its own polkit agent, clipboard history, idle and
-- lock; anything else you want started goes in user.lua.

local machine = require("configs.machine")

hl.on("hyprland.start", function()
  hl.exec_cmd("sh -c 'dbus-update-activation-environment --systemd WAYLAND_DISPLAY XDG_CURRENT_DESKTOP XCURSOR_THEME XCURSOR_SIZE NEKO_PATH AQ_DRM_DEVICES LIBVA_DRIVER_NAME VDPAU_DRIVER AMD_VULKAN_ICD VK_DRIVER_FILES __GLX_VENDOR_LIBRARY_NAME __EGL_VENDOR_LIBRARY_FILENAMES"
    .. " && systemctl --user import-environment WAYLAND_DISPLAY XDG_CURRENT_DESKTOP XCURSOR_THEME XCURSOR_SIZE NEKO_PATH AQ_DRM_DEVICES LIBVA_DRIVER_NAME VDPAU_DRIVER AMD_VULKAN_ICD VK_DRIVER_FILES __GLX_VENDOR_LIBRARY_NAME __EGL_VENDOR_LIBRARY_FILENAMES"
    .. " && sleep 1 && systemctl --user restart xdg-desktop-portal-hyprland xdg-desktop-portal-gtk xdg-desktop-portal'")
  hl.exec_cmd(machine.neko .. "/bin/neko-session start")
end)
