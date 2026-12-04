# Arch Linux + Hyprland + neko-shell Dotfiles

Personal Arch Linux desktop dotfiles and adapted `neko-shell` configuration tuned for a **Lenovo Legion Slim 5 14APH8** (AMD Ryzen 7 7840HS / Radeon 780M iGPU + NVIDIA GeForce RTX 4060 Laptop dGPU, 14.5" 2880×1800 OLED, ELAN touch fingerprint sensor).

## Highlights

- **AMD iGPU-Only Desktop + NVIDIA RTX 4060 RTD3 `D3cold`**: Entire Hyprland compositor, `neko-shell`, `neko-greeter`, portals, browsers, and media apps stay pinned to AMD Radeon 780M (`/dev/dri/amd-igpu`, RADV Vulkan, `radeonsi` VA-API), keeping the RTX 4060 in `suspended / D3cold` (`Video Memory: Off`) at idle while remaining ready on demand for CUDA or `dgpu-run <app>`.
- **Adapted `neko-shell` Desktop Shell**: Quickshell UniBar + Dynamic Island, dynamic RTX 4060 top-bar ring (appears only while the dGPU is active, zero wake at idle), OLED non-linear brightness hotkey curve, Antigravity Agents usage/quota panel, video playback MPRIS + fullscreen idle inhibition, top-bar 2-finger natural scroll, and left/right workspace bar hover tooltips & animations.
- **Direct GUI Login (`greetd` + `neko-greeter`) & Biometrics**: Minimal Hyprland + Quickshell greeter on `vt=1` with ELAN TOD touch fingerprint auth (5-attempt lockout + instant password override) mirrored in the in-session lock screen and PAM (`sudo`, `polkit-1`).
- **Precision Touchpad Gestures & Native 1:1 `neko-swipe` Plugin**: Windows-style 2/3/4-finger touchpad gestures including a custom C++23 Hyprland plugin (`neko-swipe`) with ABI-versioned builds for 1:1 pixel-tracked window switching and looping persistent workspaces `1..10`, plus workspace `1` startup & clamshell rescue.
- **Power-Aware Refresh Rates & Clamshell Policy**: Event-driven `neko-power-sync` switching between `120Hz`/max native Hz on AC (staying awake on lid close, disabling internal OLED when docked) and `60Hz` + `power-saver` + lid/idle suspend on battery.
- **Wired-Priority ARP-Flux Guard & OS-Baked Multi-Link Bandwidth Aggregation**: Event-driven `neko-network-wired-priority` prevents same-subnet Ethernet/Wi-Fi ARP flux, and the Go `neko-aggregated` daemon + in-memory `libnm` policy routing (`nm-policy-route.py`) splits downloads and streams across Ethernet, USB-tethered phones, and optional independent Wi-Fi hotspots (with Zsh auto-proxy hooks, `pacman`/`yay` streaming chunking, `neko-shell` Network Panel UI, and Zen Browser WebExtension).
- **Desktop Polish**: Frosted-glass Kitty (`0.82` opacity + Hyprland blur), Zsh (emacs keymap + shared prefix-search history) + Starship + `fastfetch` (`driverSpecific: false`), `adw-gtk3-dark` GTK 3/4 dark theme syncing for Thunar, Vicinae launcher, MPV/Moonfin VA-API configs, and Zen Browser `user.js`.

## Repository Layout

| Path | Target on System | Purpose |
| :--- | :--- | :--- |
| `.zshrc`, `.zprofile`, `.bashrc`, `.bash_profile` | `~/` | Shell startup, AMD iGPU env sourcing, `dgpu-run`, `snapshots`, Starship, `fastfetch`, Multi-Link auto-proxy hooks |
| `hypr/` | `~/.config/hypr/` | Hyprland 0.57 Lua config (`hyprland.lua`, `user.lua`, `configs/*.lua`) |
| `neko/` | `~/.config/neko/` | User `neko-shell` settings (`env`, `hardware.lua`, `shell.json`, `aggregate.json`, `wallpaper-rotation`, `defaults/agent`, `branding/screensaver.txt`) |
| `neko-shell/` | `~/neko-shell/` | Full adapted `neko-shell` checkout (QML shell, `bin/` scripts, `core/` Rust source, `default/greeter`, `default/hypr/plugins/neko-swipe`, `aggregator/` Go/Python/WebExtension source, `ADAPTATION_SUMMARY.md`) |
| `environment.d/` | `~/.config/environment.d/` | `10-amd-igpu.conf` AMD Radeon 780M + Wayland + `NEKO_PATH` environment |
| `kitty/`, `starship.toml`, `fastfetch/` | `~/.config/` | Terminal, prompt, and zero-dGPU-wake system info banner |
| `gtk-3.0/`, `gtk-4.0/`, `Thunar/`, `vicinae/` | `~/.config/` | Dark GTK 3/4 theme sync, Thunar actions/accels, Vicinae launcher settings |
| `mpv/`, `*-flags.conf`, `mimeapps.list`, `xdg-terminals.list` | `~/.config/` | AMD VA-API decode, Electron/Chromium Wayland flags, MIME defaults |
| `systemd/user/` | `~/.config/systemd/user/` | `neko-wired-priority.service` and `neko-aggregate.service` |
| `local/` | `~/.local/` | `bin/` wrappers (`moonfin`, `neko`, `neko-fetch`, `roblox`, `roblox-dgpu`), `share/applications/` CUDA-guard desktop overrides, `share/org.moonfin.linux/mpv.conf` |
| `zen/user.js` | `~/.config/zen/<profile>/user.js` | Zen Browser auto-scroll, touchpad gestures, AMD VA-API, and local Multi-Link extension prefs |
| `system/` | `/` (`/etc`, `/usr/local`) | GRUB, `mkinitcpio.conf`, `makepkg.conf` (`!debug`), NVIDIA RTD3 modprobe/udev/`nvidia-rtd3-rebind`, AMD iGPU udev symlink, zram + sysctl VM tuning, Bluetooth `AutoEnable`, `greetd` + PAM stacks |
| `patches/` | Reference patches | [`strata-nvml-d3cold`](patches/strata-nvml-d3cold/README.md) — releasing NVML FDs on LLM unload so RTX 4060 returns to `D3cold` |
| `nvim/`, `.gnupg/` | `~/.config/nvim/`, `~/.gnupg/` | Neovim and GnuPG agent configs |

## Building Compiled Components

Compiled binaries are excluded via `.gitignore` and built locally from the sources included here:

```bash
# 1. Build neko-core (Rust helper daemon for neko-shell)
cd ~/neko-shell/core && cargo build --release

# 2. Build & load the ABI-versioned Hyprland 1:1 swipe plugin
~/neko-shell/bin/neko-swipe-plugin ensure

# 3. Build the Multi-Link bandwidth aggregator daemon (Go)
cd ~/neko-shell/aggregator && go build -o neko-aggregated .
systemctl --user enable --now neko-wired-priority.service neko-aggregate.service
```

## System Services & Hardware Notes

- **Enabled system units/timers**: `greetd`, `grub-btrfsd`, `NetworkManager`, `bluetooth`, `rtkit-daemon`, `power-profiles-daemon`, `nvidia-{suspend,resume,hibernate,rtd3-rebind}`, `sshd`, `systemd-timesyncd`, `snapper-timeline.timer`, `snapper-cleanup.timer`, `paccache.timer`.
- **Enabled user services**: `neko-wired-priority.service`, `neko-aggregate.service`.
- **Power profile defaults**: `~/.local/state/neko/powerprofiles/ac` = `balanced`, `battery` = `power-saver`.
- **ELAN touch fingerprint (`04f3:0c4b`)**: Uses AUR `libfprint-tod`, `libfprint-2-tod1-elan`, and `openssl-1.1` (replacing stock `libfprint`).
- **GTK 3/4 dark theme**: Uses `adw-gtk-theme` (`adw-gtk3` / `adw-gtk3-dark` in `/usr/share/themes` or `~/.local/share/themes`).
- **Windows dual-boot clock**: `timedatectl set-local-rtc 1` prevents 5h30m timezone skew across boots.

> **Note:** Paths in systemd units, `.desktop` files, `hypr/configs/machine.lua`, `kitty/kitty.conf`, and `vicinae/settings.json` reference `/home/evie` to match the local machine; adjust the username if deploying on another account. See [`neko-shell/ADAPTATION_SUMMARY.md`](neko-shell/ADAPTATION_SUMMARY.md) for the complete chronological engineering log.
