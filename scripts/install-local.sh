#!/bin/bash
# 本机直装：按当前源码构建 build/local/app/MacKit.app（Developer ID 签名，不公证），
# 由成章的 build-receipt 写 perf/build-receipt.json，再用 install-app.py --local 装进 /Applications。
# 旧版在跑就先退出，装完在后台重开。给别人的包（公证 dmg、brew、feed）走 appship。
set -euo pipefail
cd "$(dirname "$0")/.."
PY="${MACKIT_HOST_PYTHON:-$HOME/Dev/.venv/bin/python}"
SOP="${CHAPTER_APP_SOP:-$HOME/Apps/chapter/engine/app_sop.py}"
IDENTITY="${MACKIT_SIGN_IDENTITY:-$(security find-identity -v -p codesigning | awk '/Developer ID Application/ {print $2; exit}')}"
[ -n "$IDENTITY" ] || { echo "没有 Developer ID Application 签名身份" >&2; exit 1; }
BUILD_NUMBER="${MACKIT_BUILD_NUMBER:-$(date +%Y%m%d%H)}"
# 通配要加引号原样交给回执生产器：不加引号时 shell 先把 macos/** 展开成一层目录名，回执就没把 macos/Sources 下的 Swift 算进源码（2026-11-24 回执绑错提交）。
GLOBS=('macos/**' 'mackit/**/*.py' 'bin/*' 'components/**' 'profiles/**' 'data/**' 'icon/**' VERSION LICENSE THIRD_PARTY.md install.sh
       scripts/build-app.sh scripts/build-release.py scripts/assemble-app.py scripts/localization_resources.py)
ARGS=()
for g in "${GLOBS[@]}"; do ARGS+=(--source-glob "$g"); done
"$PY" "$SOP" build-receipt --app mackit --artifact build/local/app/MacKit.app "${ARGS[@]}" \
  --build-command "MACKIT_SIGN_IDENTITY=$IDENTITY MACKIT_BUILD_NUMBER=$BUILD_NUMBER bash scripts/build-app.sh --local"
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
