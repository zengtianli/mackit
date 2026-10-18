#!/usr/bin/env python3
"""Derive the store's read-only catalog from the original download-version data.

No generated source copies are maintained or executed in the sandboxed app.
"""
import json
from pathlib import Path
import sys

ROOT = Path(__file__).resolve().parent.parent
sys.path.insert(0, str(ROOT))
from mackit.cli import EDIT  # noqa: E402


def catalog():
    templates = []
    for name, relative in EDIT.items():
        if name == "vim":  # Alias of nvim, as in the original GUI.
            continue
        path = ROOT / "components" / relative
        templates.append({"id": name, "path": "components/" + relative,
                          "content": path.read_text(encoding="utf-8")})
    return {"version": (ROOT / "VERSION").read_text().strip(),
            "keys": json.loads((ROOT / "data/keys.json").read_text()),
            "profiles": {name: json.loads((ROOT / "profiles" / (name + ".json")).read_text())["components"]
                         for name in ("developer", "tianli")},
            "templates": templates,
            "license": (ROOT / "LICENSE").read_text(),
            "thirdParty": (ROOT / "THIRD_PARTY.md").read_text()}


if __name__ == "__main__":
    destination = Path(sys.argv[1])
    destination.parent.mkdir(parents=True, exist_ok=True)
    destination.write_text(json.dumps(catalog(), ensure_ascii=False), encoding="utf-8")
