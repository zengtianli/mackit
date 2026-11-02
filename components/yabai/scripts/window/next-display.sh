#!/bin/bash
# 按显示器编号循环，保留窗口大小及其在屏幕内的位置；无需脚本附加组件。
set -euo pipefail

window=$(yabai -m query --windows --window)
displays=$(yabai -m query --displays)
move=$(jq -er --argjson window "$window" '
    sort_by(.index) as $screens
    | ($screens | map(.index) | index($window.display)) as $current
    | if length < 2 then "skip"
      elif $current == null then error("窗口所在显示器已断开")
      elif $window."is-native-fullscreen" then error("请先退出系统全屏")
      else
        $screens[$current].frame as $from
        | $screens[($current + 1) % ($screens | length)].frame as $to
        | ([$window.frame.x - $from.x, 0] | max) as $x
        | ([$window.frame.y - $from.y, 0] | max) as $y
        | ([$x, ([$to.w - $window.frame.w, 0] | max)] | min) as $dx
        | ([$y, ([$to.h - $window.frame.h, 0] | max)] | min) as $dy
        | "abs:\(($to.x + $dx) | floor):\(($to.y + $dy) | floor)"
      end
' <<< "$displays")
[ "$move" != skip ] || exit 0
wid=$(jq -er '.id' <<< "$window")
if [ "$(jq -r '."is-managed"' <<< "$window")" = true ]; then
    yabai -m window "$wid" --toggle float
fi
yabai -m window "$wid" --move "$move"
