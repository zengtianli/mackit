"""Compile our String Catalog for the direct swiftc bundle (no Xcode project)."""
import json
import plistlib
import shutil
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]


def install(resources):
    resources = Path(resources)
    catalog = ROOT / "macos/Resources/Localizable.xcstrings"
    data = json.loads(catalog.read_text())
    assert data["sourceLanguage"] == "en"
    resources.mkdir(parents=True, exist_ok=True)
    shutil.copy2(catalog, resources / catalog.name)
    for language in ("en", "zh-Hans"):
        values = {}
        for key, entry in data["strings"].items():
            unit = entry["localizations"][language]["stringUnit"]
            assert unit["state"] == "translated" and unit["value"], key
            values[key] = unit["value"]
        folder = resources / (language + ".lproj")
        folder.mkdir(exist_ok=True)
        (folder / "Localizable.strings").write_bytes(plistlib.dumps(values, fmt=plistlib.FMT_BINARY))
        (folder / "InfoPlist.strings").write_bytes(plistlib.dumps({
            "CFBundleDisplayName": "MacKit · 配置助手"  # 两种语言都写双名：显示名中英都带，Spotlight 搜中文、英文都出来（规则见 ~/Dev/tools/dev/lib/tools/macapp/display_name.py）
        }, fmt=plistlib.FMT_BINARY))
