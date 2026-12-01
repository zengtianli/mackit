#!/bin/bash
# Finder 在前台时，跳到选中替身的原件：软链、一串软链、Finder 替身都认，选了几个就在访达里把几个原件都选中。
# 其他 App 在前台时什么也不做。由 skhd 调用（Karabiner 只改键，不跑程序）。
# 给脚本和 Agent 用：finder-reveal-original.sh --print [文件…] 只打印原件路径，不开窗口、不发通知；
# 不给文件就读访达当前选中的。每行一个原件；不是替身的、原件找不到的写到标准错误，有一个就返回 1。

mode=reveal
if [ "$1" = "--print" ]; then
    mode=print
    shift
elif [ $# -gt 0 ]; then
    echo "用法: $0 [--print [文件…]]" >&2
    exit 1
fi

if [ "$mode" = reveal ]; then
    case "$(/usr/bin/lsappinfo info -only bundleid "$(/usr/bin/lsappinfo front)")" in
        *'"com.apple.finder"'*) ;;
        *) exit 0 ;;
    esac
fi

# 给了文件就换成绝对路径（不解析软链本身），交给访达按“所在文件夹里的这一项”去找。
args=()
for f in "$@"; do
    case "$f" in
        /*) ;;
        *) f="$PWD/$f" ;;
    esac
    args+=("${f%/}")
done

out=$(/usr/bin/osascript - "$mode" "${args[@]}" <<'APPLESCRIPT'
on run argv
    set mode to item 1 of argv
    set found to {}
    set paths to ""
    set problems to ""
    tell application "Finder"
        if (count of argv) > 1 then
            set picked to {}
            repeat with i from 2 to (count of argv)
                set p to item i of argv
                set AppleScript's text item delimiters to "/"
                set leafName to last text item of p
                set dirPath to (text items 1 thru -2 of p) as text
                set AppleScript's text item delimiters to ""
                try
                    set end of picked to item leafName of folder ((POSIX file (dirPath & "/")) as alias)
                on error
                    set problems to problems & "找不到：" & p & linefeed
                end try
            end repeat
        else
            set picked to selection as list
        end if
        repeat with f in picked
            set f to contents of f
            if class of f is alias file then
                try
                    set o to original item of f
                    set end of found to o
                    set paths to paths & POSIX path of (o as alias) & linefeed
                on error
                    set problems to problems & "原件找不到：" & (name of f) & linefeed
                end try
            else
                set problems to problems & "不是替身：" & (name of f) & linefeed
            end if
        end repeat
        if mode is "reveal" and (count of found) > 0 then
            reveal found
            activate
        end if
    end tell
    return ((count of found) as text) & linefeed & paths & "--" & linefeed & problems
end run
APPLESCRIPT
) || exit 1

count=$(printf '%s\n' "$out" | /usr/bin/head -n 1)
paths=$(printf '%s\n' "$out" | /usr/bin/sed -n '2,/^--$/p' | /usr/bin/sed '$d')
problems=$(printf '%s\n' "$out" | /usr/bin/sed '1,/^--$/d')

if [ "$mode" = print ]; then
    [ -n "$paths" ] && printf '%s\n' "$paths"
    [ -n "$problems" ] && printf '%s\n' "$problems" >&2
    [ -z "$problems" ] && [ "$count" -gt 0 ]
    exit
fi

if [ "$count" -gt 0 ]; then
    first=$(/usr/bin/basename "$(printf '%s\n' "$paths" | /usr/bin/head -n 1)")
    if [ "$count" -gt 1 ]; then msg="已跳到 $count 个原件：$first 等"; else msg="已跳到原件：$first"; fi
    [ -n "$problems" ] && msg="${msg}（$(printf '%s\n' "$problems" | /usr/bin/grep -c .) 个没跳）"
elif [ -n "$problems" ]; then
    msg=$(printf '%s\n' "$problems" | /usr/bin/head -n 1)
else
    msg="先在访达里选中替身"
fi
/usr/bin/osascript -e 'on run argv' -e 'display notification (item 1 of argv) with title "显示原件"' -e 'end run' -- "$msg"
