-- Adapted for Lenovo Legion Slim 5 14APH8 (Ryzen 7 7840HS / Radeon 780M + RTX 4060 RTD3)
-- Entire Hyprland session, neko-shell, and desktop apps run strictly on AMD Radeon 780M iGPU.
-- NVIDIA RTX 4060 stays in RTD3 D3cold when idle and wakes on demand for CUDA / dgpu-run.

hl.env("AQ_DRM_DEVICES", "/dev/dri/amd-igpu")
hl.env("LIBVA_DRIVER_NAME", "radeonsi")
hl.env("VDPAU_DRIVER", "radeonsi")
hl.env("AMD_VULKAN_ICD", "RADV")
hl.env("VK_DRIVER_FILES", "/usr/share/vulkan/icd.d/radeon_icd.json")
hl.env("__GLX_VENDOR_LIBRARY_NAME", "mesa")
hl.env("__EGL_VENDOR_LIBRARY_FILENAMES", "/usr/share/glvnd/egl_vendor.d/50_mesa.json")
