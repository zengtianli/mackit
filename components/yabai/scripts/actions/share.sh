#!/bin/bash
# ⌃⇧⌘S 共享选中的文件：弹系统共享面板（隔空投送、微信、邮件……）。由 skhd 调用（Karabiner 只改键，不跑程序）。
#   访达在前台：共享访达里选中的项；替身（软链、Finder 替身）先换成原件，发出去的是真文件。
#   Sift 在前台：发分布式通知 cyou.tianli.sift.share-selection，Sift 自己对选中行弹共享面板（和它菜单里的“共享…”同一个）。
#   其他 App 在前台：什么也不做。
# share-picker.swift 第一次用或改过之后自动编译到 ~/Library/Caches/mackit。
# 给脚本和 Agent 用：share.sh <文件…> 直接对这些文件弹面板，不看前台是谁。

export LC_ALL=en_US.UTF-8
here=$(/usr/bin/dirname "$(/usr/bin/readlink -f "$0")")
src="$here/share-picker.swift"
bin="$HOME/Library/Caches/mackit/share-picker"
notify() {
    /usr/bin/osascript -e 'on run argv' -e 'display notification (item 1 of argv) with title "共享"' -e 'end run' -- "$1"
}

files=()
if [ $# -gt 0 ]; then
    files=("$@")
else
    front=$(/usr/bin/lsappinfo info -only bundleid "$(/usr/bin/lsappinfo front)")
    case "$front" in
        *'"com.apple.finder"'*) ;;
        *'"cyou.tianli.sift"'*)
            /usr/bin/osascript -l JavaScript -e 'ObjC.import("Foundation"); $.NSDistributedNotificationCenter.defaultCenter.postNotificationNameObjectUserInfoDeliverImmediately("cyou.tianli.sift.share-selection", $(), $(), true)' >/dev/null
            exit 0 ;;
        *) exit 0 ;;
    esac
    # 访达选中项的路径，一行一个；替身先交给 finder-reveal-original.sh --print 换成原件。
    picked=$(/usr/bin/osascript -e 'tell application "Finder" to set s to selection as alias list' \
        -e 'set out to ""' -e 'repeat with f in s' -e 'set out to out & POSIX path of f & linefeed' -e 'end repeat' -e 'return out')
    [ -n "$picked" ] || { notify "先在访达里选中要共享的文件"; exit 0; }
    while IFS= read -r p; do
        [ -n "$p" ] || continue
        p="${p%/}"
        if [ -L "$p" ] || /usr/bin/mdls -raw -name kMDItemKind "$p" 2>/dev/null | /usr/bin/grep -qiE '^(alias|替身)$'; then
            o=$("$here/finder-reveal-original.sh" --print "$p" 2>/dev/null | /usr/bin/head -n 1)
            [ -n "$o" ] && p="${o%/}"
        fi
        files+=("$p")
    done <<< "$picked"
fi

if [ ! -x "$bin" ] || [ "$src" -nt "$bin" ]; then
    /bin/mkdir -p "$(/usr/bin/dirname "$bin")"
    /usr/bin/swiftc -O "$src" -o "$bin" 2>/dev/null || { notify "share-picker 编译失败：xcrun swiftc $src"; exit 1; }
fi
/usr/bin/nohup "$bin" "${files[@]}" >/dev/null 2>&1 &
