#!/bin/bash
set -euo pipefail
MACKIT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
cd "$MACKIT_DIR"
VERSION="$(cat VERSION)"
ARCH="$(uname -m)"
APP="$MACKIT_DIR/build/app/MacKit.app"
codesign --verify --deep --strict "$APP"
DMG="$MACKIT_DIR/dist/releases/MacKit-$VERSION-$ARCH.dmg"
if [ -e "$DMG" ]; then mv "$DMG" "$MACKIT_DIR/build/previous-MacKit.dmg"; fi
# dmg layout is the shared packager's (~/Dev/tools/dev/lib/tools/macapp/release_packager.py); only the call stays here.
"$HOME/Dev/.venv/bin/python" "$HOME/Dev/tools/dev/lib/tools/macapp/release_packager.py" dmg --app "$APP" --out "$DMG" --volname MacKit >/dev/null
ditto -c -k --sequesterRsrc --keepParent "$APP" "$MACKIT_DIR/dist/releases/MacKit-$VERSION-$ARCH.zip"
python3 scripts/release-checksums.py
printf '%s\n' "$DMG"
