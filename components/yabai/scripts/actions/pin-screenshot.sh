#!/bin/bash
# 截图后钉在屏幕最上层：系统截图框选 → 图片同时进剪贴板 → 用 pin-image 浮窗贴在原位置。
# 按 Esc 取消截图就什么也不做；钉住的图双击关掉（点过之后 Esc 也行）。图片留在 ~/Pictures/钉图，超过 7 天的自动清掉。
# pin-image.swift 第一次用或改过之后自动编译到 ~/Library/Caches/mackit。由 skhd 调用（Karabiner 只改键，不跑程序）。

export LC_ALL=en_US.UTF-8
here=$(/usr/bin/dirname "$(/usr/bin/readlink -f "$0")")
src="$here/pin-image.swift"
bin="$HOME/Library/Caches/mackit/pin-image"
notify() {
    /usr/bin/osascript -e 'on run argv' -e 'display notification (item 1 of argv) with title "钉图"' -e 'end run' -- "$1"
}

if [ ! -x "$bin" ] || [ "$src" -nt "$bin" ]; then
    /bin/mkdir -p "$(/usr/bin/dirname "$bin")"
    /usr/bin/swiftc -O "$src" -o "$bin" 2>/dev/null || { notify "pin-image 编译失败：xcrun swiftc $src"; exit 1; }
fi

dir="$HOME/Pictures/钉图"
/bin/mkdir -p "$dir"
/usr/bin/find "$dir" -name '*.png' -mtime +7 -exec /bin/rm -f {} + 2>/dev/null
file="$dir/钉图 $(/bin/date +%Y-%m-%d\ %H.%M.%S).png"

# 和 ⇧⌘4 同一个框选：拖动选区域，按空格改选窗口，Esc 取消。
/usr/sbin/screencapture -i -x "$file"
[ -s "$file" ] || exit 0

/usr/bin/osascript -e 'on run argv' -e 'set the clipboard to (read (POSIX file (item 1 of argv)) as «class PNGf»)' -e 'end run' -- "$file"
/usr/bin/nohup "$bin" "$file" >/dev/null 2>&1 &
