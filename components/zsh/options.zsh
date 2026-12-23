# Interactive options: history and vi keys. PATH and editor live in environment.zsh.
HISTFILE="$HOME/.zsh_history"
# zsh rewrites the file down to SAVEHIST on exit: keep it far above any history a user brings along.
HISTSIZE=1000000
SAVEHIST=1000000
setopt APPEND_HISTORY SHARE_HISTORY HIST_IGNORE_ALL_DUPS AUTO_CD
bindkey -v
KEYTIMEOUT=10
