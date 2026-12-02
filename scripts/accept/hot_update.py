"""Exercise the application-language catalog through today's and the released MacKit CLI."""
import hashlib
import io
import json
import os
from pathlib import Path
import plistlib
import subprocess
import sys
import zipfile

from _common import OUT_DIR, ROOT, finish, isolated_home


# Published v0.3.7. Pin the object so comparing to a future moving tag cannot
# silently turn the compatibility test into a second run of today's client.
LEGACY_COMMIT = "8803988d8cd32050832c3a236403f294c40fcbd6"
CATALOG = Path("data/application-settings.json")
BATCH = {"copy": {"system": "Use device language"}, "languages": {"en": "English (updated)"},
         "future_layout": {"compact": True}}


def digest(data):
    return hashlib.sha256(data).hexdigest()


def read_screen(client, home):
    command = [sys.executable, "-I", "-B", str(client / "bin/mackit"), "--home",
               str(home), "apps", "list", "--json"]
    result = subprocess.run(command, env=dict(os.environ, HOME=str(home)),
                            check=True, capture_output=True, timeout=30)
    response = json.loads(result.stdout)
    screen = response["applications"]
    assert response["ok"] and screen["isolated"] and not screen["problems"]
    row, = screen["apps"]
    return {"copy": screen["copy"], "status": row["status"], "choices": row["languages"]}


def exercise(client, home):
    bundle = home / "Applications/Editor.app/Contents"
    bundle.mkdir(parents=True)
    (bundle / "Info.plist").write_bytes(plistlib.dumps({
        "CFBundleIdentifier": "example.mackit.Editor", "CFBundleLocalizations": ["en"]}))
    override = home / ".config/mackit/application-settings.json"
    override.parent.mkdir(parents=True)
    catalog = json.loads((client / CATALOG).read_bytes())
    baseline = read_screen(client, home)
    override.write_text(json.dumps(BATCH))
    updated = read_screen(client, home)
    expected = {"copy": {**catalog["copy"], **BATCH["copy"]}, "status": BATCH["copy"]["system"],
                "choices": [{"id": "system", "label": BATCH["copy"]["system"]},
                            {"id": "en", "label": BATCH["languages"]["en"]}]}
    # Both syntactically broken and unsupported field shapes should restore bundled values.
    fallbacks = []
    for invalid in ("{", '["broken"]', '{"copy":{"system":false},"languages":42}'):
        override.write_text(invalid)
        fallbacks.append(read_screen(client, home))
    default = {"copy": catalog["copy"], "status": catalog["copy"]["system"],
               "choices": [{"id": "system", "label": catalog["copy"]["system"]},
                           {"id": "en", "label": catalog["languages"]["en"]}]}
    return {"observed": {"baseline": baseline, "updated": updated, "fallbacks": fallbacks},
            "override": updated == expected and updated != baseline,
            "malformed_fallback": baseline == default and all(item == default for item in fallbacks),
            "cli_sha256": digest((client / "mackit/cli.py").read_bytes()),
            "parser_sha256": digest((client / "mackit/application_settings.py").read_bytes()),
            "catalog_sha256": digest((client / CATALOG).read_bytes())}


def main():
    with isolated_home() as temporary:
        work = Path(temporary)
        current = exercise(ROOT, work / "current-home")
        # A Chapter build copy may omit Git history. SOP_OUT_DIR stays in the real checkout.
        repo = ROOT if (ROOT / ".git").exists() else OUT_DIR.resolve().parents[1]
        archive = subprocess.run(["git", "-C", str(repo), "archive", "--format=zip",
                                  LEGACY_COMMIT, "bin/mackit", "mackit", str(CATALOG), "VERSION"],
                                 capture_output=True, check=True, timeout=30)
        legacy_root = work / "legacy-release"
        with zipfile.ZipFile(io.BytesIO(archive.stdout)) as release:
            release.extractall(legacy_root)
        legacy = exercise(legacy_root, work / "legacy-home")
    checks = {"override": current["override"], "malformed_fallback": current["malformed_fallback"],
              "legacy_client": legacy["override"] and legacy["malformed_fallback"]}
    original = {"app_id": "mackit", "method": "real_product", "checks": checks,
                "command": "mackit --home <isolated-home> apps list --json",
                "batch": BATCH, "current": current, "legacy_commit": LEGACY_COMMIT, "legacy": legacy}
    raw = (json.dumps(original, ensure_ascii=False, indent=2) + "\n").encode()
    sha = digest(raw)
    OUT_DIR.mkdir(parents=True, exist_ok=True)
    path = OUT_DIR / ("hot_update.checks-" + sha[:16] + ".json")
    path.write_bytes(raw)
    passed = all(checks.values())
    finish("hot_update", "现行及已发行 CLI 的包外文案与语言名称、损坏回退和兼容性" +
           ("均通过" if passed else "未通过"), app_id="mackit", method="real_product",
           evidence=str(Path("perf/acceptance", path.name)), evidence_sha256=sha, checks=checks)
    return 0 if passed else 1


if __name__ == "__main__":
    raise SystemExit(main())
