#!/usr/bin/env python3
"""Capture both languages from production views, then run Chapter's read-only standard.

No installed App, foreground window, production preferences or input events are used.
The queue's code binding is authoritative; standalone runs query the same binding API.
"""
import json
import os
from pathlib import Path
import subprocess
import sys

from _common import ROOT, isolated_home
from native_ui import source_candidate


def main():
    sys.path.insert(0, str(Path.home() / "Apps/chapter/engine"))
    import app_sop
    import localization
    app = app_sop.load_apps("mackit")[0]
    def binding():
        return app_sop.monitor_inputs(app, {"monitor": {"hash_cache": {}}})["bindings"]["code"]
    current = binding()
    expected = os.environ.get("SOP_CODE_BINDING_SHA256") or current
    assert expected == current, "Queue code input changed before capture"
    candidate = source_candidate()
    destination = ROOT / "perf/acceptance/l10n"
    screenshots, checks = {}, {}
    for language in ("en", "zh-Hans"):
        output = destination / language
        output.mkdir(parents=True, exist_ok=True)
        with isolated_home() as home:
            env = dict(os.environ, SOP_OUT_DIR=str(output), PYTHONDONTWRITEBYTECODE="1")
            result = subprocess.run([str(candidate / "Contents/MacOS/MacKit"),
                "--ui-self-test", "--demo-home", home, "-AppleLanguages", f"({language})",
                "-AppleLocale", "en_US" if language == "en" else "zh_CN"],
                cwd=ROOT, env=env, capture_output=True, text=True, timeout=150)
            if result.returncode:
                raise AssertionError(result.stdout + result.stderr)
            data = json.loads(result.stdout)
            assert data["ok"] and data["language"] == language, data
            assert all(data["checks"].values()), data
            screenshots[language] = [str(Path(language) / name) for name in data["screenshots"]]
            checks.update({language + "." + key: value for key, value in data["checks"].items()})
    assert binding() == current, "Production input changed during screenshots"
    receipt = {"ok": True, "input_sha256": expected, "screenshots": screenshots,
               "checks": checks, "artifact": "source-built acceptance candidate; not installed"}
    (destination / "capture.json").write_text(json.dumps(receipt, ensure_ascii=False, indent=2) + "\n")
    result = localization.inspect(app, input_sha256=expected)
    print(json.dumps(result, ensure_ascii=False, indent=2))
    return 0 if result["passed"] else 1


if __name__ == "__main__":
    raise SystemExit(main())
