#!/bin/bash

set -euo pipefail

if (( EUID != 0 )); then
  echo "Please run as root: sudo $0" >&2
  exit 1
fi

NEKO_DIR=/home/evie/neko-shell
GREETER_SRC="$NEKO_DIR/default/greeter"

echo "==> Installing fastfetch, JetBrainsMono Nerd Font, starship, and greetd..."
pacman -S --needed --noconfirm fastfetch ttf-jetbrains-mono-nerd starship greetd

echo "==> Configuring greeter user and runtime state directory..."
if id greeter > /dev/null 2>&1; then
  usermod -aG video greeter
fi
cat > /etc/tmpfiles.d/greetd-state.conf << 'EOF'
d /run/greetd-state 0750 greeter greeter -
EOF
systemd-tmpfiles --create /etc/tmpfiles.d/greetd-state.conf

echo "==> Installing greetd helper scripts..."
cat > /usr/local/lib/greeter-skip-fprint << 'EOF'
#!/bin/bash
# One-shot PAM helper for manual password override (docked mode / sensor unreachable).
# Returns 0 only when the greeter UI writes the flag, skipping pam_fprintd.so straight
# to pam_unix.so (password required). Can only tighten auth, never bypass it.
flag=/run/greetd-state/skip-fprint
if [[ -f $flag ]]; then
  rm -f "$flag"
  exit 0
fi
exit 1
EOF
chmod 0755 /usr/local/lib/greeter-skip-fprint

cat > /usr/local/bin/neko-hyprland-session << 'EOF'
#!/bin/bash
if [[ -f "$HOME/.config/environment.d/10-amd-igpu.conf" ]]; then
  set -a
  source "$HOME/.config/environment.d/10-amd-igpu.conf"
  set +a
fi
[[ ":$PATH:" != *":$HOME/.local/bin:"* ]] && export PATH="$HOME/.local/bin:$PATH"
exec /usr/bin/start-hyprland
EOF
chmod 0755 /usr/local/bin/neko-hyprland-session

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

echo "==> Deploying neko-greeter UI to /etc/greetd/neko-greeter..."
install -d -m 0755 /etc/greetd/neko-greeter
install -m 0644 "$GREETER_SRC/shell.qml" /etc/greetd/neko-greeter/shell.qml
install -m 0644 "$GREETER_SRC/hyprland.lua" /etc/greetd/neko-greeter/hyprland.lua
wallpaper=$(readlink -f /home/evie/.local/state/neko/current/background 2> /dev/null || echo /usr/share/hypr/wall0.png)
[[ -f $wallpaper ]] || wallpaper=/usr/share/hypr/wall0.png
install -m 0644 "$wallpaper" /etc/greetd/neko-greeter/wallpaper.png

echo "==> Configuring /etc/greetd/config.toml..."
if [[ -f /etc/greetd/config.toml && ! -f /etc/greetd/config.toml.before-neko ]]; then
  cp -a /etc/greetd/config.toml /etc/greetd/config.toml.before-neko
fi
cat > /etc/greetd/config.toml << 'EOF'
[terminal]
vt = 1

[default_session]
command = "/usr/local/bin/neko-greeter-session"
user = "greeter"
EOF

echo "==> Configuring PAM for greetd and neko-lock-fingerprint..."
if [[ -f /etc/pam.d/greetd && ! -f /etc/pam.d/greetd.before-neko ]]; then
  cp -a /etc/pam.d/greetd /etc/pam.d/greetd.before-neko
fi
cat > /etc/pam.d/greetd << 'EOF'
#%PAM-1.0

auth       [success=1 default=ignore] pam_exec.so quiet /usr/local/lib/greeter-skip-fprint
auth       sufficient                 pam_fprintd.so max-tries=5 timeout=30
auth       include                    system-local-login
account    include                    system-local-login
password   include                    system-local-login
session    include                    system-local-login
EOF

cat > /etc/pam.d/neko-lock-fingerprint << 'EOF'
#%PAM-1.0
# neko lock screen fingerprint auth (1 try per PAM call; Service.qml enforces 5-attempt lockout)
auth     required  pam_fprintd.so max-tries=1 timeout=30
account  required  pam_unix.so
EOF

echo "==> Enabling greetd.service (takes effect on next reboot or logout)..."
systemctl enable greetd.service

echo "==> Switching evie's default shell to /usr/bin/zsh..."
chsh -s /usr/bin/zsh evie

echo "==> Updating Kitty font to JetBrainsMono Nerd Font Mono..."
if [[ -f /home/evie/.config/kitty/kitty.conf ]]; then
  sed -i 's/^font_family.*/font_family      JetBrainsMono Nerd Font Mono/' /home/evie/.config/kitty/kitty.conf
  chown evie:evie /home/evie/.config/kitty/kitty.conf
fi

echo "==> Removing temporary sudoers drop-in if present and creating Snapper snapshot..."
rm -f /etc/sudoers.d/99-agy-temp
snapper -c root create --description "neko-shell-ux-polish"
snapper -c root list

echo "==> System setup complete!"
