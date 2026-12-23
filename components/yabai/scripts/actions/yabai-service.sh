#!/bin/bash
# 启停 yabai 服务，结果用系统通知显示。只动 yabai：skhd 要一直在，快捷键才有人接。
# 由 skhd 调用（Karabiner 只改键，不跑程序）。

yabai=$(PATH=/opt/homebrew/bin:/usr/local/bin:$PATH command -v yabai) || exit 0

# 命令成功不等于进程已经起来或退出，最多等 3 秒看结果。
settled() {
    for _ in {1..30}; do
        if /usr/bin/pgrep -qx yabai; then [ "$1" = on ] && return; else [ "$1" = off ] && return; fi
        /bin/sleep 0.1
    done
    return 1
}

if /usr/bin/pgrep -qx yabai; then
    if "$yabai" --stop-service && settled off; then m="yabai 已停止"; else m="yabai 没能停止"; fi
else
    if "$yabai" --start-service && settled on; then m="yabai 已启动"; else m="yabai 没能启动"; fi
fi
/usr/bin/osascript -e "display notification \"$m\" with title \"窗口平铺\""
