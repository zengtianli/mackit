"""Choose the native test binary once, before pytest starts its workers."""
import os
from pathlib import Path
import sys

from _common import ROOT
from native_ui import source_candidate


def main():
    environment = os.environ.copy()
    supplied = environment.get("SOP_INSTALLED_APP")
    bundle = supplied or environment.get("MACKIT_APP")
    chapter = Path.home() / "Apps/chapter/engine"
    if not bundle and (chapter / "app_sop.py").is_file():
        sys.path.insert(0, str(chapter))
        import app_sop
        installed = Path("/Applications/MacKit.app")
        app = app_sop.load_apps("mackit")[0]
        if app_sop.verify_build_receipt(app, installed)[0]:
            bundle = str(installed)
    if bundle:
        environment["MACKIT_APP"] = bundle
    if supplied or "MACKIT_NATIVE" not in environment:
        native = (Path(bundle) if bundle else source_candidate()) / "Contents/MacOS/MacKit"
        environment["MACKIT_NATIVE"] = str(native)
    if not os.access(environment["MACKIT_NATIVE"], os.X_OK):
        raise SystemExit("MacKit native test binary is missing")
    os.chdir(ROOT)
    os.execve(sys.executable, [sys.executable, "-m", "pytest", "-n", "auto",
                              "--dist", "loadfile", "-q", "tests"], environment)


if __name__ == "__main__":
    main()
