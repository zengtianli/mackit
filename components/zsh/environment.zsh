# Environment for every shell that reads zshrc, interactive or not: PATH and editor.
# Paths are deduplicated; no package installation at startup.
typeset -U path PATH
path=("$HOME/.local/bin" /opt/homebrew/bin /opt/homebrew/sbin /usr/local/bin $path)
export EDITOR=nvim
export VISUAL=nvim
