#!/bin/bash
# Yazi 里压缩、解压、转换几个键的动作：files.sh zip|unzip|md|docx|pdf 文件…
# 先写进同盘的临时目录，成功后才改成正式名字；同名文件已经在就叫“名字 2”，不覆盖。
# 由 keymap.toml 调用，文件由 Yazi 的 %s 给出（选中的；没选就是光标所在的）。

fail() { printf '%s\n' "$1" >&2; exit 1; }

kind=$1
shift
[ $# -gt 0 ] || fail "没有选中文件"

work=
trap '[ -z "$work" ] || /bin/rm -rf "$work"' EXIT

parent() { case "$1" in */*) printf '%s\n' "${1%/*}/" ;; *) printf './\n' ;; esac; }
stem() { local name=${1##*/}; printf '%s\n' "$([ -n "${name%.*}" ] && printf %s "${name%.*}" || printf %s "$name")"; }

# publish 成品 目录/名字 后缀
publish() {
    local to="$2$3" n=2
    while [ -e "$to" ] || [ -L "$to" ]; do to="$2 $n$3"; n=$((n + 1)); done
    /bin/mv -n "$1" "$to" && [ ! -e "$1" ] || fail "没能写入 $to"
}

begin() {
    work=$(/usr/bin/mktemp -d "$1.mackit.XXXXXX") || fail "这个目录不能写入：$1"
}

finish() { /bin/rm -rf "$work"; work=; }

case "$kind" in
    zip)
        dir=$(parent "$1")
        names=()
        for f in "$@"; do
            [ "$(parent "$f")" = "$dir" ] || fail "选中的文件不在同一个目录，没有压缩"
            names+=("./${f##*/}")
        done
        begin "$PWD/"
        (cd "$dir" && zip -r "$work/out.zip" "${names[@]}") || fail "压缩失败"
        publish "$work/out.zip" "$PWD/$(stem "$1")" .zip
        ;;
    unzip)
        for f in "$@"; do
            begin "$PWD/"
            /bin/mkdir "$work/out"
            unzip "$f" -d "$work/out" </dev/null
            # 1 只是有警告，内容已经解出来。
            [ $? -le 1 ] || fail "解压失败：$f"
            publish "$work/out" "$PWD/$(stem "$f")" ""
            finish
        done
        ;;
    md | docx | pdf)
        for f in "$@"; do
            dir=$(parent "$f")
            out="$dir$(stem "$f")"
            [ ! "$f" -ef "$out.$kind" ] || fail "已经是 .$kind 文件：$f"
            begin "$dir"
            if [ "$kind" = md ]; then
                markitdown "$f" >"$work/out.md"
            else
                pandoc "$f" -o "$work/out.$kind"
            fi || fail "转换失败：$f"
            publish "$work/out.$kind" "$out" ".$kind"
            finish
        done
        ;;
    *) fail "用法：files.sh zip|unzip|md|docx|pdf 文件…" ;;
esac
