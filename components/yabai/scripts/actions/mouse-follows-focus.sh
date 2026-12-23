#!/bin/bash
# 鼠标跟焦开关（yabai 的 mouse_follows_focus），结果用系统通知显示。
# 由 skhd 调用（Karabiner 只改键，不跑程序）。

yabai=$(PATH=/opt/homebrew/bin:/usr/local/bin:$PATH command -v yabai) || exit 0
if ! now=$("$yabai" -m config mouse_follows_focus); then
    m="yabai 没有应答，鼠标跟焦没有改"
elif [ "$now" = on ]; then
    if "$yabai" -m config mouse_follows_focus off; then m="鼠标跟焦 已关"; else m="鼠标跟焦 没能关掉"; fi
else
    if "$yabai" -m config mouse_follows_focus on; then m="鼠标跟焦 已开"; else m="鼠标跟焦 没能打开"; fi
fi
/usr/bin/osascript -e "display notification \"$m\" with title \"窗口平铺\""
