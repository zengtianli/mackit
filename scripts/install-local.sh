#!/bin/bash
# 本机直装：按当前源码构建 build/local/app/MacKit.app（Developer ID 签名，不公证），
# 同一次签名构建由成章写装机与候选两份回执，再用 install-app.py --local 装进 /Applications。
# 旧版在跑就先退出，装完在后台重开。给别人的包（公证 dmg、brew、feed）走 appship。
set -euo pipefail
# 不带参数：-h/--help 只打印上面的说明，其它参数拒绝（打错一个选项不会触发装机）。
if [ $# -gt 0 ]; then
  case "$1" in
    -h|--help) [ $# -eq 1 ] && { sed -n '2,4p' "$0" | sed 's/^# //'; exit 0; } ;;
  esac
  echo "install-local.sh 不带参数（收到：$*）" >&2; exit 2
fi
cd "$(dirname "$0")/.."
PY="${MACKIT_HOST_PYTHON:-$HOME/Dev/.venv/bin/python}"
SOP="${CHAPTER_APP_SOP:-$HOME/Apps/chapter/engine/app_sop.py}"
IDENTITY="${MACKIT_SIGN_IDENTITY:-$(security find-identity -v -p codesigning | awk '/Developer ID Application/ {print $2; exit}')}"
[ -n "$IDENTITY" ] || { echo "没有 Developer ID Application 签名身份" >&2; exit 1; }
BUILD_NUMBER="${MACKIT_BUILD_NUMBER:-$(date +%Y%m%d%H)}"
MACKIT_SIGN_IDENTITY="$IDENTITY" MACKIT_BUILD_NUMBER="$BUILD_NUMBER" \
  "$PY" "$(dirname "$SOP")/candidate.py" own-build --repo . -- "bash scripts/build-app.sh --local"
WAS_RUNNING=0
for pid in $(/usr/bin/pgrep -f '^/Applications/MacKit.app/Contents/MacOS/MacKit' || true); do
  WAS_RUNNING=1; kill "$pid" 2>/dev/null || true
done
if [ "$WAS_RUNNING" = 1 ]; then
  for _ in 1 2 3 4 5 6 7 8 9 10; do /usr/bin/pgrep -f '^/Applications/MacKit.app/Contents/MacOS/MacKit' >/dev/null || break; sleep 0.5; done
  for pid in $(/usr/bin/pgrep -f '^/Applications/MacKit.app/Contents/MacOS/MacKit' || true); do kill -9 "$pid" 2>/dev/null || true; done
fi
"$PY" scripts/install-app.py --local --source build/local/app/MacKit.app
[ "$WAS_RUNNING" = 1 ] && /usr/bin/open -g -j /Applications/MacKit.app || true
# 菜单栏小程序 MacKit Lid 开着（mackit lid menubar on）就重启它，换上新装的那份。
LID_JOB="gui/$(id -u)/cyou.tianli.mackit.lid"
/bin/launchctl print "$LID_JOB" >/dev/null 2>&1 && /bin/launchctl kickstart -k "$LID_JOB" || true
