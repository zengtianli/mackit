#!/bin/bash
# Standalone macOS application. Local Xcode selection reuses the shared resolver;
# public builders can use their selected Xcode with xcrun normally.
#   bash scripts/build-app.sh          release build: build/app/MacKit.app + dist/releases source archives
#   bash scripts/build-app.sh --local  development build: build/local/app/MacKit.app; dist/releases is not touched
# Neither mode installs, launches, notarizes or publishes anything.
set -euo pipefail
MACKIT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
cd "$MACKIT_DIR"
LANE_DIR="$HOME/Dev/tools/dev/lib/tools/macapp/ios"
if [ -f "$LANE_DIR/sim_lane.py" ] && [ -z "${SIM_LANE_BUILD_SLOT_HELD:-}" ]; then
  exec "${MACKIT_HOST_PYTHON:-python3}" - "$LANE_DIR" "$MACKIT_DIR/scripts/build-app.sh" "$@" <<'PY'
import subprocess
import sys

sys.path.insert(0, sys.argv[1])
from sim_lane import BuildSlot, Busy

try:
    with BuildSlot("MacKit macOS build", wait=0):
        raise SystemExit(subprocess.call(["/bin/bash", *sys.argv[2:]]))
except Busy as error:
    print(error, file=sys.stderr)
    raise SystemExit(75)
PY
fi
LIFECYCLE_VENDOR="${APP_LIFECYCLE_VENDOR:-$HOME/Dev/tools/dev/lib/tools/macapp/swift-shared/vendor-lifecycle.py}"
# --batch: the keys page list (BatchList, plain rows); --find: ⌘F in this page (PageFind). Owner standard rule 6, 2026-11-27.
if [ -f "$LIFECYCLE_VENDOR" ]; then python3 "$LIFECYCLE_VENDOR" --platform mac --target-source-dir "$MACKIT_DIR/macos/Sources" --batch --find --lane; fi
if [ "${1:-}" = "--local" ]; then
  export MACKIT_APP_DIR="$MACKIT_DIR/build/local/app" MACKIT_RELEASE_DIR="$MACKIT_DIR/build/local/releases"
elif [ -n "${1:-}" ]; then
  echo "usage: bash scripts/build-app.sh [--local]" >&2; exit 2
fi
if [ -f "$HOME/Dev/tools/dev/lib/tools/macapp/xcode_env.sh" ]; then
  source "$HOME/Dev/tools/dev/lib/tools/macapp/xcode_env.sh"
  xcode_env_use macosx
fi
PYTHON="${MACKIT_BUILD_PYTHON:-$MACKIT_DIR/build/app-venv/bin/python}"
if [ -z "${MACKIT_BUILD_PYTHON:-}" ]; then
  # Chapter's APFS source copies omit gitignored build environments. Prepare
  # the same pinned toolchain as a fresh checkout, using uv's shared cache.
  if [ ! -x "$PYTHON" ]; then
    uv venv --python 3.12 "$MACKIT_DIR/build/app-venv"
  fi
  if ! "$PYTHON" -c 'import PyInstaller; assert PyInstaller.__version__ == "6.22.0"' >/dev/null 2>&1; then
    uv pip install --python "$PYTHON" pyinstaller==6.22.0
  fi
fi
if [ ! -x "$PYTHON" ]; then
  echo "Build interpreter is not executable: $PYTHON" >&2
  exit 1
fi
VERSION="$(cat VERSION)"
ARCH="$(uname -m)"
APP="${MACKIT_APP_DIR:-$MACKIT_DIR/build/app}/MacKit.app"
IDENTITY="${MACKIT_SIGN_IDENTITY:--}"
mkdir -p build/native "${MACKIT_RELEASE_DIR:-dist/releases}"
xcrun swiftc -swift-version 5 -O -parse-as-library -target "$ARCH-apple-macos14.0" -sdk "$(xcrun --sdk macosx --show-sdk-path)" macos/Sources/*.swift -o build/native/MacKit
# MacKit Lid: the menu bar helper (main.swift with top-level code, so no -parse-as-library); it lives at Contents/Helpers.
xcrun swiftc -swift-version 5 -O -target "$ARCH-apple-macos14.0" -sdk "$(xcrun --sdk macosx --show-sdk-path)" macos/LidBar/*.swift -o build/native/MacKitLid
# Keep the array nonempty: macOS Bash 3.2 treats an empty array as unset under -u.
PYINSTALLER_ARGS=(--noconfirm --clean --onedir --name mackit --paths "$MACKIT_DIR" --distpath build/frozen --workpath build/pyinstaller --specpath build --target-arch "$ARCH")
if [ "$IDENTITY" != '-' ]; then PYINSTALLER_ARGS+=(--codesign-identity "$IDENTITY"); fi
"$PYTHON" -m PyInstaller "${PYINSTALLER_ARGS[@]}" bin/mackit
"$PYTHON" scripts/build-release.py
"$PYTHON" scripts/assemble-app.py
cp build/native/MacKit "$APP/Contents/MacOS/MacKit"
LID="$APP/Contents/Helpers/MacKit Lid.app"
cp build/native/MacKitLid "$LID/Contents/MacOS/MacKitLid"
cp icon/AppIcon.icns "$APP/Contents/Resources/AppIcon.icns"
if [ "$IDENTITY" = '-' ]; then
  codesign --force --deep --sign - "$APP"
else
  codesign --force --options runtime --timestamp --sign "$IDENTITY" "$LID"
  codesign --force --options runtime --timestamp --sign "$IDENTITY" "$APP/Contents/MacOS/MacKit"
  codesign --force --options runtime --timestamp --sign "$IDENTITY" "$APP"
fi
codesign --verify --deep --strict "$APP"
printf '%s\n' "$APP"
echo "Local install: python3 scripts/install-app.py --local. Packages for others (notarized dmg, brew, feed): appship ship --app mackit (~/Apps/appship)."
