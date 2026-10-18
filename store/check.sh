#!/bin/bash
# Read-only build contract. Build/self-test commands are documented in README.md.
set -euo pipefail
cd "$(dirname "$0")"
PY="${MACKIT_STORE_PYTHON:-$HOME/Dev/.venv/bin/python}"
[ -x "$PY" ] || PY=python3
"$PY" -B - <<'PY'
from pathlib import Path
import json, plistlib, struct, yaml
from resources import catalog
spec = yaml.safe_load(Path('project.yml').read_text())
target = spec['targets']['MacKit']
settings = {**spec['settings']['base'], **target['settings']['base']}
assert str(settings['MARKETING_VERSION']) == Path('../VERSION').read_text().strip()
assert settings['PRODUCT_BUNDLE_IDENTIFIER'] == 'cyou.tianli.mackit'
assert settings['DEVELOPMENT_TEAM'] == 'B9LJH93LA4'
assert settings['CODE_SIGN_STYLE'] == 'Automatic'
assert 'APP_STORE' in settings['SWIFT_ACTIVE_COMPILATION_CONDITIONS'].split()
expected = {'com.apple.security.app-sandbox': True,
            'com.apple.security.files.user-selected.read-write': True}
assert target['entitlements']['properties'] == expected
assert plistlib.loads(Path('MacKit.entitlements').read_bytes()) == expected
assert [s['path'] for s in target['sources']] == ['../macos/Sources/Models.swift', 'Sources', 'Assets.xcassets']
assert 'Lifecycle' not in json.dumps(target['sources'])
data = catalog()
assert len(data['keys']) > 100 and len(data['templates']) >= 15
assert all(t['content'] for t in data['templates'])
icons = Path('Assets.xcassets/AppIcon.appiconset')
images = json.loads((icons/'Contents.json').read_text())['images']
assert len(images) == 10
for item in images:
    size = int(item['size'].split('x')[0]) * int(item['scale'][0])
    raw = (icons/item['filename']).read_bytes()
    assert raw[:8] == b'\x89PNG\r\n\x1a\n' and struct.unpack('>II', raw[16:24]) == (size, size)
print(f"store/check.sh: ok ({len(data['keys'])} keys, {len(data['templates'])} templates, 2 entitlements, 10 icons)")
PY
