#
# ~/.bash_profile
#

[[ -f ~/.bashrc ]] && . ~/.bashrc

[[ ":$PATH:" != *":$HOME/.local/bin:"* ]] && export PATH="$HOME/.local/bin:$PATH"

# Export AMD Radeon 780M iGPU environment before Hyprland launches from TTY
if [[ -f "$HOME/.config/environment.d/10-amd-igpu.conf" ]]; then
  set -a
  source "$HOME/.config/environment.d/10-amd-igpu.conf"
  set +a
fi
