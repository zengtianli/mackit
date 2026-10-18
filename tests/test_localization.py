"""The direct compiler must ship the same translations that the GUI resolves."""
import importlib.util
import json
from pathlib import Path
import plistlib
import tempfile

ROOT = Path(__file__).resolve().parents[1]


def test_bundle_catalog_and_dynamic_format_contract():
    spec = importlib.util.spec_from_file_location("localization_resources", ROOT / "scripts/localization_resources.py")
    module = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(module)
    catalog = json.loads((ROOT / "macos/Resources/Localizable.xcstrings").read_text())
    with tempfile.TemporaryDirectory() as directory:
        module.install(directory)
        for language in ("en", "zh-Hans"):
            values = plistlib.loads((Path(directory) / (language + ".lproj") / "Localizable.strings").read_bytes())
            assert values.keys() == catalog["strings"].keys()
            for key, value in values.items():
                assert key.count("%@") == value.count("%@"), (language, key)
            assert values["安装配置"] == ("Install Configuration" if language == "en" else "安装配置")
        assert (Path(directory) / "Localizable.xcstrings").read_bytes() == (ROOT / "macos/Resources/Localizable.xcstrings").read_bytes()


def test_language_declarations():
    info = plistlib.loads((ROOT / "macos/Info.plist").read_bytes())
    assert info["CFBundleDevelopmentRegion"] == "en"
    assert info["CFBundleLocalizations"] == ["en", "zh-Hans"]
