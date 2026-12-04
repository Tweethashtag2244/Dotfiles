#
# ~/.bashrc
#

# If not running interactively, don't do anything
[[ $- != *i* ]] && return

alias ls='ls --color=auto'
alias grep='grep --color=auto'
alias snapshots='sudo snapper -c root list'
if command -v starship > /dev/null 2>&1; then
  eval "$(starship init bash)"
else
  PS1='\[\e[36m\]\u\[\e[90m\]@\[\e[34m\]\h \[\e[97m\]\w \[\e[32m\]❯\[\e[0m\] '
fi

# System info banner on new interactive Hyprland terminals
if [[ -n ${HYPRLAND_INSTANCE_SIGNATURE:-} && -t 1 && -z ${NEKO_NO_FETCH:-} ]]; then
  if command -v fastfetch > /dev/null 2>&1; then
    fastfetch
  elif command -v neko-fetch > /dev/null 2>&1; then
    neko-fetch
  fi
fi

# Run an OpenGL/Vulkan app explicitly on the NVIDIA RTX 4060 dGPU (CUDA works directly without this)
dgpu-run() {
  env -u VK_DRIVER_FILES -u __EGL_VENDOR_LIBRARY_FILENAMES -u __GLX_VENDOR_LIBRARY_NAME prime-run "$@"
}

[[ ":$PATH:" != *":$HOME/.local/bin:"* ]] && export PATH="$HOME/.local/bin:$PATH"
