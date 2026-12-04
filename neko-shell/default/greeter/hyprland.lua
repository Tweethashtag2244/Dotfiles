-- Minimal Hyprland compositor config for neko-greeter (run by greetd on AMD Radeon 780M iGPU).
-- Never wakes the NVIDIA RTX 4060 dGPU (AQ_DRM_DEVICES=/dev/dri/amd-igpu).

hl.env("AQ_DRM_DEVICES", "/dev/dri/amd-igpu")
hl.env("LIBVA_DRIVER_NAME", "radeonsi")
hl.env("AMD_VULKAN_ICD", "RADV")
hl.env("VK_DRIVER_FILES", "/usr/share/vulkan/icd.d/radeon_icd.json")
hl.env("__GLX_VENDOR_LIBRARY_NAME", "mesa")
hl.env("__EGL_VENDOR_LIBRARY_FILENAMES", "/usr/share/glvnd/egl_vendor.d/50_mesa.json")
hl.env("QT_QPA_PLATFORM", "wayland")
hl.env("XCURSOR_SIZE", "24")

hl.monitor({ output = "eDP-1", mode = "2880x1800@120", position = "0x0", scale = 1.5 })
hl.monitor({ output = "", mode = "preferred", position = "auto", scale = "auto" })

hl.config({
  animations = {
    enabled = false,
  },
  xwayland = {
    enabled = false,
  },
  misc = {
    disable_hyprland_logo = true,
    disable_splash_rendering = true,
    background_color = "0xff0f131c",
  },
  debug = {
    vfr = true,
  },
  input = {
    kb_layout = "us",
    numlock_by_default = true,
    touchpad = {
      natural_scroll = true,
      tap_to_click = true,
    },
  },
})

hl.on("hyprland.start", function()
  hl.exec_cmd("sh -c '/usr/bin/qs -n -p /etc/greetd/neko-greeter; hyprctl dispatch \"hl.dsp.exit()\"'")
end)
