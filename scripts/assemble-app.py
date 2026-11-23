"""Assemble from the public source archive and the frozen, relocatable engine."""
from pathlib import Path
import os, plistlib, shutil, tarfile, subprocess, sys
ROOT=Path(__file__).resolve().parents[1]
version=(ROOT/"VERSION").read_text().strip()
# MACKIT_APP_DIR / MACKIT_RELEASE_DIR: set by build-app.sh --local so a development build never touches dist/releases.
app=Path(os.environ.get("MACKIT_APP_DIR") or ROOT/"build/app")/"MacKit.app"
if app.exists():
    if app.is_symlink():raise ValueError("Refusing to replace linked app")
    shutil.rmtree(app)
(app/"Contents/MacOS").mkdir(parents=True)
resources=app/"Contents/Resources";resources.mkdir()
from localization_resources import install as install_localization
install_localization(resources)
with tarfile.open(Path(os.environ.get("MACKIT_RELEASE_DIR") or ROOT/"dist/releases")/f"mackit-v{version}.tar.gz") as archive:
    archive.extractall(resources,filter="data")
(resources/f"mackit-v{version}").rename(resources/"core")
core=resources/"core"
shutil.copy2(ROOT/"build/frozen/mackit/mackit",core/"bin/mackit")
shutil.copytree(ROOT/"build/frozen/mackit/_internal",core/"bin/_internal",symlinks=True)
# Lightweight bundle: the app runs only bin/mackit, mackit, components, profiles and data
# (the same allowlist gui.ensure_source copies). Tests, docs, build scripts, the icon
# source set and READMEs stay in the public source archive, not in the installed app.
for name in ("tests","docs","scripts","macos","icon","README.md","README_EN.md"):
    target=core/name
    if target.is_dir() and not target.is_symlink():shutil.rmtree(target)
    elif target.exists():target.unlink()
# Drop the local symbol table from the embedded interpreter (about 1.7 MB); exported
# symbols stay, so extension loading and tracebacks are unchanged. The strip invalidates
# the freezer's signature: re-sign with the release identity, ad-hoc builds use --deep later.
libpython=next((core/"bin/_internal").glob("libpython*.dylib"))
subprocess.run(["strip","-x",str(libpython)],check=True)
identity=os.environ.get("MACKIT_SIGN_IDENTITY","-")
if identity!="-":subprocess.run(["codesign","--force","--options","runtime","--timestamp","--sign",identity,str(libpython)],check=True)
python_license=subprocess.check_output([sys.executable,"-c","import sys;from pathlib import Path;print(Path(sys.base_prefix)/f'lib/python{sys.version_info.major}.{sys.version_info.minor}/LICENSE.txt')"],text=True).strip()
shutil.copy2(python_license,resources/"Python-LICENSE.txt")
plist=plistlib.loads((ROOT/"macos/Info.plist").read_text().replace("__VERSION__",version).encode())
# A local acceptance build can retain the public semantic version without replacing its release assets.
if os.environ.get("MACKIT_BUILD_NUMBER"):
    plist["CFBundleVersion"] = os.environ["MACKIT_BUILD_NUMBER"]
(app/"Contents/Info.plist").write_bytes(plistlib.dumps(plist))
# MacKit Lid (menu bar helper): same version and build; build-app.sh copies its binary into Contents/MacOS.
lid=app/"Contents/Helpers/MacKit Lid.app/Contents"
(lid/"MacOS").mkdir(parents=True)
helper=plistlib.loads((ROOT/"macos/LidBar/Info.plist").read_text().replace("__VERSION__",version).encode())
if os.environ.get("MACKIT_BUILD_NUMBER"):helper["CFBundleVersion"]=os.environ["MACKIT_BUILD_NUMBER"]
(lid/"Info.plist").write_bytes(plistlib.dumps(helper))
print(app)
