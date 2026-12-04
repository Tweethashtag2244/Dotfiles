# neko's zsh setup: oh-my-zsh with the eastwood theme, suggestions as you
# type and syntax highlighting. install.sh puts it in ~/.zshrc when you have
# none; it's yours from then on.

# oh-my-zsh from the package (oh-my-zsh-git), or a copy of your own
if [[ -d $HOME/.oh-my-zsh ]]; then
  export ZSH="$HOME/.oh-my-zsh"
else
  export ZSH=/usr/share/oh-my-zsh
  # The package updates with the system, and can't be written to
  zstyle ':omz:update' mode disabled
fi
export EDITOR='nvim'
export VISUAL='nvim'
export GPG_TTY=$(tty)

ZSH_THEME="eastwood"
# The package keeps its cache out of the read-only install
ZSH_CACHE_DIR=${XDG_CACHE_HOME:-$HOME/.cache}/oh-my-zsh
[[ -d $ZSH_CACHE_DIR ]] || mkdir -p "$ZSH_CACHE_DIR"

plugins=(
  git
  archlinux
)
# The two plugins come as oh-my-zsh custom plugins in a copy of your own, or
# as Arch packages, sourced after it
for plugin in zsh-autosuggestions zsh-syntax-highlighting; do
  [[ -d ${ZSH_CUSTOM:-$ZSH/custom}/plugins/$plugin ]] && plugins+=($plugin)
done

[[ -f $ZSH/oh-my-zsh.sh ]] && source "$ZSH/oh-my-zsh.sh"

# Core Zsh history, completion, and keybindings when oh-my-zsh is not installed
if [[ ! -f $ZSH/oh-my-zsh.sh ]]; then
  HISTFILE="${HOME}/.zsh_history"
  HISTSIZE=50000
  SAVEHIST=50000
  setopt APPEND_HISTORY INC_APPEND_HISTORY SHARE_HISTORY
  setopt HIST_IGNORE_DUPS HIST_IGNORE_ALL_DUPS HIST_IGNORE_SPACE HIST_REDUCE_BLANKS EXTENDED_HISTORY

  # Explicitly use emacs keymap (EDITOR=nvim otherwise forces viins mode)
  bindkey -e
  autoload -Uz up-line-or-beginning-search down-line-or-beginning-search
  zle -N up-line-or-beginning-search
  zle -N down-line-or-beginning-search

  # Arrow keys (normal + application cursor modes + terminfo)
  bindkey '^[[A' up-line-or-beginning-search
  bindkey '^[[B' down-line-or-beginning-search
  bindkey '^[OA' up-line-or-beginning-search
  bindkey '^[OB' down-line-or-beginning-search
  [[ -n ${terminfo[kcuu1]:-} ]] && bindkey "${terminfo[kcuu1]}" up-line-or-beginning-search
  [[ -n ${terminfo[kcud1]:-} ]] && bindkey "${terminfo[kcud1]}" down-line-or-beginning-search

  # Home / End / Delete / Ctrl+Arrows / Ctrl+R
  bindkey '^[[H' beginning-of-line
  bindkey '^[[F' end-of-line
  bindkey '^[OH' beginning-of-line
  bindkey '^[OF' end-of-line
  bindkey '^[[3~' delete-char
  bindkey '^[[1;5C' forward-word
  bindkey '^[[1;5D' backward-word
  bindkey '^R' history-incremental-search-backward
  [[ -n ${terminfo[khome]:-} ]] && bindkey "${terminfo[khome]}" beginning-of-line
  [[ -n ${terminfo[kend]:-} ]] && bindkey "${terminfo[kend]}" end-of-line
  [[ -n ${terminfo[kdch1]:-} ]] && bindkey "${terminfo[kdch1]}" delete-char

  # Tab completion (case-insensitive menu select)
  mkdir -p "${XDG_CACHE_HOME:-$HOME/.cache}/zsh"
  autoload -Uz compinit
  compinit -d "${XDG_CACHE_HOME:-$HOME/.cache}/zsh/zcompdump"
  zstyle ':completion:*' menu select
  zstyle ':completion:*' matcher-list 'm:{a-zA-Z}={A-Za-z}'
fi

# Prompt theming: use starship when installed, else fall back to a clean neko-themed prompt when oh-my-zsh isn't present
if command -v starship > /dev/null 2>&1; then
  eval "$(starship init zsh)"
elif [[ ! -f $ZSH/oh-my-zsh.sh ]]; then
  autoload -Uz vcs_info
  precmd() { vcs_info }
  zstyle ':vcs_info:git:*' formats ' %F{magenta}(%b)%f'
  setopt PROMPT_SUBST
  PROMPT='%F{cyan}%n%f%F{8}@%f%F{blue}%m%f %F{white}%~%f${vcs_info_msg_0_} %(?.%F{green}❯%f.%F{red}❯%f) '
fi

# The package isn't a git checkout, so `omz update` updates it with yay
if [[ $ZSH == /usr/share/oh-my-zsh ]]; then
  function _omz::update {
    echo "oh-my-zsh comes from the oh-my-zsh-git package; updating it with yay"
    yay -S oh-my-zsh-git
  }
fi

for plugin in zsh-autosuggestions zsh-syntax-highlighting; do
  (( ${plugins[(Ie)$plugin]} )) && continue
  [[ -f /usr/share/zsh/plugins/$plugin/$plugin.zsh ]] && source /usr/share/zsh/plugins/$plugin/$plugin.zsh
done
unset plugin

# System info banner on new interactive Hyprland terminals
if [[ -n ${HYPRLAND_INSTANCE_SIGNATURE:-} && -t 1 && -z ${NEKO_NO_FETCH:-} ]]; then
  if command -v fastfetch > /dev/null 2>&1; then
    fastfetch
  elif command -v neko-fetch > /dev/null 2>&1; then
    neko-fetch
  fi
fi

alias update='yay -Syu'
alias n='nvim'
alias :q='exit'
alias sn='sudo nvim'
alias snapshots='sudo snapper -c root list'
alias z='zeditor'
alias c='code-insiders --ozone-platform=wayland'
alias obsidian='obsidian --enable-features=UseOzonePlatform --ozone-platform=wayland'
alias icat='kitten icat'
alias open='xdg-open'

# Compile and run a C or C++ file: run hello.cpp
function run() {
  local filename="$1"
  local extension="${filename##*.}"
  if [[ ! -f $filename ]]; then
    echo "Error: File '$filename' does not exist."
    return 1
  fi
  case "$extension" in
    cpp) g++ -o "${filename%.*}" "$filename" && ./"${filename%.*}" ;;
    c) gcc -o "${filename%.*}" "$filename" && ./"${filename%.*}" ;;
    *) echo "Error: Unsupported file extension '$extension'." ;;
  esac
}

# Run an OpenGL/Vulkan app explicitly on the NVIDIA RTX 4060 dGPU (CUDA works directly without this)
function dgpu-run() {
  env -u VK_DRIVER_FILES -u __EGL_VENDOR_LIBRARY_FILENAMES -u __GLX_VENDOR_LIBRARY_NAME prime-run "$@"
}

# Neko Multi-Link bandwidth aggregation shortcuts & automatic terminal/package pooling
alias dl='neko-dl'
alias net-links='neko-aggregate status'
alias net-speed='neko-aggregate speedtest'
alias net-watch='neko-aggregate watch'
alias net-boost='neko-aggregate run'

function _neko_multilink_active() {
  local f="${XDG_RUNTIME_DIR:-/tmp}/neko/aggregate.json"
  [[ -r $f ]] && [[ $(< "$f") == *'"aggregating":true'* ]]
}

# Zero-fork precmd hook: automatically routes all CLI tools (flatpak, curl, git,
# go, pip, uv, npm, cargo, yt-dlp, aria2c, yay, etc.) through Multi-Link whenever
# 2+ uplinks are active, and automatically clears them when single-link or paused.
function _neko_multilink_sync_env() {
  if _neko_multilink_active; then
    if [[ -z ${HTTP_PROXY:-} || ${_NEKO_MULTILINK_EXPORTED:-0} == 1 ]]; then
      export HTTP_PROXY="http://127.0.0.1:17421"
      export HTTPS_PROXY="http://127.0.0.1:17421"
      export ALL_PROXY="socks5h://127.0.0.1:17422"
      export http_proxy="http://127.0.0.1:17421"
      export https_proxy="http://127.0.0.1:17421"
      export all_proxy="socks5h://127.0.0.1:17422"
      export NO_PROXY="localhost,127.0.0.1,::1,192.168.0.0/16,10.0.0.0/8,172.16.0.0/12,.local"
      export no_proxy="$NO_PROXY"
      _NEKO_MULTILINK_EXPORTED=1
    fi
  elif [[ ${_NEKO_MULTILINK_EXPORTED:-0} == 1 ]]; then
    unset HTTP_PROXY HTTPS_PROXY ALL_PROXY http_proxy https_proxy all_proxy NO_PROXY no_proxy
    _NEKO_MULTILINK_EXPORTED=0
  fi
}

autoload -Uz add-zsh-hook
add-zsh-hook precmd _neko_multilink_sync_env
_neko_multilink_sync_env

function sudo() {
  if _neko_multilink_active; then
    /home/evie/neko-shell/bin/neko-aggregate-sudo "$@"
  else
    command sudo "$@"
  fi
}

function yay() {
  if _neko_multilink_active; then
    command yay --sudo /home/evie/neko-shell/bin/neko-aggregate-sudo "$@"
  else
    command yay "$@"
  fi
}

function curl() {
  if [[ -t 1 ]] && _neko_multilink_active; then
    /home/evie/neko-shell/bin/neko-curl-wrap "$@"
  else
    command curl "$@"
  fi
}

if ! (( $+commands[wget] )); then
  function wget() {
    /home/evie/neko-shell/bin/neko-dl "$@"
  }
fi

export PATH=$PATH:$HOME/.spicetify:$HOME/.cargo/bin:$HOME/.local/bin
