# Interactive options: history and vi keys. PATH and editor live in environment.zsh.
HISTFILE="$HOME/.zsh_history"
HISTSIZE=50000
SAVEHIST=50000
setopt APPEND_HISTORY SHARE_HISTORY HIST_IGNORE_ALL_DUPS AUTO_CD
bindkey -v
KEYTIMEOUT=10
