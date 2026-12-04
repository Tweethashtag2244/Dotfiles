#!/bin/bash

set -euo pipefail

if (( EUID != 0 )); then
  echo "Please run as root: sudo $0" >&2
  exit 1
fi

GREETER_SRC=/home/evie/neko-shell/default/greeter

echo "==> Updating /usr/local/bin/neko-greeter-session (use start-hyprland + writable greeter HOME)..."
cat > /usr/local/bin/neko-greeter-session << 'EOF'
#!/bin/bash
export AQ_DRM_DEVICES=/dev/dri/amd-igpu
export LIBVA_DRIVER_NAME=radeonsi
export VDPAU_DRIVER=radeonsi
export AMD_VULKAN_ICD=RADV
export VK_DRIVER_FILES=/usr/share/vulkan/icd.d/radeon_icd.json
export __GLX_VENDOR_LIBRARY_NAME=mesa
export __EGL_VENDOR_LIBRARY_FILENAMES=/usr/share/glvnd/egl_vendor.d/50_mesa.json
export QT_QPA_PLATFORM=wayland
export HOME="${XDG_RUNTIME_DIR:-/tmp}/greeter-home"
export XDG_CONFIG_HOME="$HOME/.config"
export XDG_STATE_HOME="$HOME/.local/state"
export XDG_CACHE_HOME="$HOME/.cache"
mkdir -p "$XDG_CONFIG_HOME" "$XDG_STATE_HOME" "$XDG_CACHE_HOME"
exec /usr/bin/start-hyprland -- -c /etc/greetd/neko-greeter/hyprland.lua
EOF
chmod 0755 /usr/local/bin/neko-greeter-session

echo "==> Updating /etc/greetd/neko-greeter/{shell.qml,hyprland.lua}..."
install -d -m 0755 /etc/greetd/neko-greeter
install -m 0644 "$GREETER_SRC/shell.qml" /etc/greetd/neko-greeter/shell.qml
install -m 0644 "$GREETER_SRC/hyprland.lua" /etc/greetd/neko-greeter/hyprland.lua

echo "==> Fixing udev rule permissions on 60-libfprint-2-tod1-elan.rules..."
if [[ -f /usr/lib/udev/rules.d/60-libfprint-2-tod1-elan.rules ]]; then
  chmod 0644 /usr/lib/udev/rules.d/60-libfprint-2-tod1-elan.rules
fi

echo "==> Verifying greeter Hyprland config..."
Hyprland --verify-config -c /etc/greetd/neko-greeter/hyprland.lua | tail -n 5

echo "==> Taking updated Snapper snapshot..."
snapper -c root create --description "neko-greeter-fixed"
snapper -c root list

echo "==> Greeter update complete!"
