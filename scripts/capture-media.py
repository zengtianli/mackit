"""Re-capture the product page's app screenshots offscreen from the installed build (Chapter sop.capture).

    python3 scripts/capture-media.py              # Chinese interface (the product page's own screenshots)
    python3 scripts/capture-media.py --lang en    # English interface, for the English page

Builds build/media-capture/MacKit Media Capture.app from macos/Sources plus scripts/capture/main.swift (the
production views; the App's own @main in UISelfTest.swift is left out) with a private bundle id and LSUIElement,
whose engine is a one-line wrapper around the installed /Applications/MacKit.app engine. Each screenshot is a
separate process started with the App's own `-page` / `-section` verification arguments on the real HOME
(read-only snapshot and window status). The window sits outside every display, never becomes key or active,
and receives no input; the window server composites it and the process reads back its own window only.

Writes site/media/app.png, window.png, window-hotkeys.png, perf/media-capture.json and the app_screenshots
record in site/media/manifest.json. The CLI replay video and terminal.png are not touched.
--lang en writes the same three images to site/media/en/, perf/media-capture-en.json and app_screenshots_en;
it touches nothing of the Chinese set and does not re-run the CLI replay review.
Exit 75 (defer) when the installed App does not match the current build receipt or the build slot is busy.
"""
import argparse
import datetime
import hashlib
import json
import os
from pathlib import Path
import platform
import plistlib
import shlex
import shutil
import subprocess
import sys
import tempfile
from localization_resources import install as install_localization

ROOT = Path(__file__).resolve().parents[1]
INSTALLED = Path(os.environ.get("MACKIT_CAPTURE_APP", "/Applications/MacKit.app"))
DEFER = 75
LANGUAGES = {"zh": "(zh-Hans)", "en": "(en)"}
SHOTS = [("app.png", ["-page", "keys"]),
         ("window.png", ["-page", "window"]),
         ("window-hotkeys.png", ["-page", "window", "-section", "hotkeys"])]
METHOD = ("Production SwiftUI views (macos/Sources) in a window outside every display that never becomes key or "
          "active; window-server image of the capture process's own window. Receipt-matched installed engine on the real "
          "HOME (read-only snapshot). No input events, activation or screen recording.")


def sha256(path):
    return hashlib.sha256(Path(path).read_bytes()).hexdigest()


def build(version, build_number):
    app = ROOT / "build/media-capture/MacKit Media Capture.app"
    if app.exists():
        shutil.rmtree(app)
    contents = app / "Contents"
    (contents / "MacOS").mkdir(parents=True)
    engine = contents / "Resources/core/bin/mackit"
    engine.parent.mkdir(parents=True)
    engine.write_text("#!/bin/sh\nexec " + shlex.quote(str(INSTALLED / "Contents/Resources/core/bin/mackit")) + ' "$@"\n')
    engine.chmod(0o755)
    info = plistlib.loads((ROOT / "macos/Info.plist").read_bytes())
    info.update(CFBundleIdentifier="cyou.tianli.mackit.media-capture", LSUIElement=True,
                CFBundleShortVersionString=version, CFBundleVersion=build_number, CFBundleExecutable="MacKit")
    (contents / "Info.plist").write_bytes(plistlib.dumps(info))
    shutil.copy2(ROOT / "icon/AppIcon.icns", contents / "Resources/AppIcon.icns")
    install_localization(contents / "Resources")
    sources = sorted(p for p in (ROOT / "macos/Sources").glob("*.swift") if p.name != "UISelfTest.swift")
    sdk = subprocess.check_output(["xcrun", "--sdk", "macosx", "--show-sdk-path"], text=True).strip()
    subprocess.run(["xcrun", "swiftc", "-swift-version", "5", "-Onone", "-parse-as-library",
                    "-target", platform.machine() + "-apple-macos14.0", "-sdk", sdk,
                    *map(str, sources), str(ROOT / "scripts/capture/main.swift"),
                    "-o", str(contents / "MacOS/MacKit")], cwd=ROOT, check=True, timeout=600)
    subprocess.run(["codesign", "--force", "--sign", "-", str(app)], check=True, capture_output=True)
    return app, sources


def review_replay(engine, media):
    """Run the operations shown in the labelled CLI replay against the installed engine."""
    steps = ["mackit keys 编号", "mackit edit nvim-keys --print", "mackit plan --components zsh,nvim",
             "mackit apply --components zsh,nvim", "mackit doctor --components zsh,nvim", "mackit restore"]
    transcript = (media / "transcript.txt").read_text().splitlines()
    shown = [line.removeprefix("$ ") for line in transcript if line.startswith("$ ")]
    assert shown == steps + ["cat ~/.zshrc"], "Replay changed; review the steps against the revised video"
    original = "# My original shell configuration\n"
    results = {}
    with tempfile.TemporaryDirectory(prefix="mackit-replay-") as directory:
        home = Path(directory).resolve()
        zshrc = home / ".zshrc"
        zshrc.write_text(original)
        env = {"HOME": str(home), "PATH": "/usr/bin:/bin:/usr/sbin:/sbin", "LANG": "en_US.UTF-8",
               "XDG_CONFIG_HOME": str(home / ".config")}
        for command in ["mackit prepare", *steps]:
            result = subprocess.run([str(engine), "--home", str(home), *shlex.split(command)[1:]],
                                    cwd=home, env=env, text=True, capture_output=True, check=True, timeout=45)
            results[command] = result.stdout.strip()
        source = home / ".local/share/mackit"
        assert Path(results[steps[1]]).resolve() == source / "components/nvim/lua/config/keymaps.lua"
        assert "<leader>nl" in results[steps[0]] and "backup + install" in results[steps[2]]
        assert json.loads(results[steps[3]])["changed"] > 0 and json.loads(results[steps[4]])["issues"] == []
        assert not zshrc.is_symlink() and zshrc.read_text() == original
        results[shown[-1]] = zshrc.read_text().strip()
    return {"commands": results, "video_sha256": sha256(media / "tutorial.mp4"),
            "captions_sha256": sha256(media / "tutorial.vtt"), "transcript_sha256": sha256(media / "transcript.txt")}


def main():
    parser = argparse.ArgumentParser(description="Re-capture the product page's app screenshots offscreen.")
    parser.add_argument("--lang", choices=sorted(LANGUAGES), default="zh", help="interface language (default: zh)")
    lang = parser.parse_args().lang
    version = (ROOT / "VERSION").read_text().strip()
    try:
        installed = plistlib.loads((INSTALLED / "Contents/Info.plist").read_bytes())
    except OSError:
        print(f"{INSTALLED} is not installed; capture after installing {version}.")
        return DEFER
    if installed.get("CFBundleShortVersionString") != version:
        print(f"Installed {installed.get('CFBundleShortVersionString')} is not VERSION {version}; capture after installing it.")
        return DEFER
    sys.path.insert(0, str(Path.home() / "Apps/chapter/engine"))
    import app_sop
    product = next(iter(app_sop.load_apps("mackit")), None)
    if product is None:
        # `lifecycle: frozen` leaves the fleet list but stays published; read its own registration so the
        # receipt check below still applies.
        import yaml
        registry = ROOT / "project.yaml"
        product = app_sop._app_row(ROOT, {"dir": str(ROOT), "bundle_id": None}, registry,
                                   yaml.safe_load(registry.read_text()), None, set(), set())
    valid, why = app_sop.verify_build_receipt(product, INSTALLED)
    if not valid:
        print(why, file=sys.stderr)
        return DEFER
    ui_digest = app_sop.app_source_snapshot(product, product["sop"]["ui"])["sha256"]
    build_number = installed["CFBundleVersion"]
    sys.path.insert(0, str(Path.home() / "Dev/tools/dev/lib/tools/macapp/ios"))
    from sim_lane import BuildSlot, Busy
    try:
        with BuildSlot("MacKit offscreen screenshots", wait=0):
            app, sources = build(version, build_number)
    except Busy as error:
        print(error, file=sys.stderr)
        return DEFER
    executable = app / "Contents/MacOS/MacKit"
    media = ROOT / "site/media"
    folder = media if lang == "zh" else media / lang
    folder.mkdir(exist_ok=True)
    replay = review_replay(INSTALLED / "Contents/Resources/core/bin/mackit", media) if lang == "zh" else None
    records = []
    with tempfile.TemporaryDirectory(prefix="mackit-capture-") as tmp:
        staged = []
        for name, args in SHOTS:
            out = Path(tmp) / name
            result = subprocess.run([str(executable), *args, "-AppleLanguages", LANGUAGES[lang], "--out", str(out)], cwd=ROOT,
                                    capture_output=True, text=True, timeout=180)
            lines = [l for l in result.stdout.splitlines() if l.startswith("{")]
            data = json.loads(lines[-1]) if lines else {"ok": False, "error": (result.stdout + result.stderr)[-800:]}
            if result.returncode or not data.get("ok"):
                raise SystemExit(f"{name}: {data.get('error')}")
            if (data["width"], data["height"]) != (1080, 790) or out.stat().st_size < 50_000:
                raise SystemExit(f"{name}: unexpected image {data['width']}x{data['height']} {out.stat().st_size} B")
            if data["on_screen"] or data["key"] or data["active"] or data["app_version"] != version:
                raise SystemExit(f"{name}: capture conditions not met: {data}")
            staged.append((name, out))
            records.append({"file": str((folder / name).relative_to(ROOT)), "arguments": args, "page": data["page"], "title": data["title"],
                            "window_frame": data["window_frame"], "width": data["width"], "height": data["height"],
                            "app_version": data["app_version"], "captured_at": datetime.datetime.now().astimezone().isoformat(timespec="seconds")})
        if not app_sop.verify_build_receipt(product, INSTALLED)[0] or ui_digest != app_sop.app_source_snapshot(product, product["sop"]["ui"])["sha256"]:
            raise SystemExit("Build or UI inputs changed during capture; keep previous media")
        for (name, out), record in zip(staged, records):
            shutil.copyfile(out, folder / name)
            record["sha256"] = sha256(folder / name)
    evidence = {"version": version, "build": build_number, "installed_app": str(INSTALLED),
                "installed_executable_sha256": sha256(INSTALLED / "Contents/MacOS/MacKit"),
                "ui_sources_sha256": {str(p.relative_to(ROOT)): sha256(p) for p in sources},
                "method": METHOD, "records": records, "ui_source_sha256": ui_digest}
    if replay:
        evidence["cli_replay_review"] = replay
    record_name = "media-capture.json" if lang == "zh" else f"media-capture-{lang}.json"
    (ROOT / "perf" / record_name).write_text(json.dumps(evidence, ensure_ascii=False, indent=2) + "\n")
    manifest_path = media / "manifest.json"
    manifest = json.loads(manifest_path.read_text())
    if lang != "zh":
        manifest[f"app_screenshots_{lang}"] = {
            "version": version, "build": build_number, "executable_sha256": evidence["installed_executable_sha256"],
            "evidence": f"../../perf/{record_name}", "captured_at": records[-1]["captured_at"],
            "scope": f"{lang}/app.png, {lang}/window.png and {lang}/window-hotkeys.png: the same pages with the App's "
                     "English interface, captured offscreen by the same script."}
        manifest_path.write_text(json.dumps(manifest, ensure_ascii=False, indent=2) + "\n")
        print(json.dumps({"ok": True, "version": version, "files": [r["file"] for r in records]}, ensure_ascii=False))
        return 0
    manifest["app_screenshots"] = {
        "version": version, "build": build_number, "executable_sha256": evidence["installed_executable_sha256"],
        "evidence": "../../perf/media-capture.json", "captured_at": records[-1]["captured_at"],
        "scope": "App screenshots (app.png, window.png, window-hotkeys.png) re-captured offscreen from the production "
                 "views with the receipt-matched installed engine; the CLI replay video and terminal.png keep their own labelled version."}
    manifest.setdefault("reused_for", {})[version] = {
        "reviewed_at": records[-1]["captured_at"], "evidence": "../../perf/media-capture.json",
        "reason": "3 张原生窗口截图已重新采集。另附的 CLI 回放保留原版号和录制时间；在当前装机版的空 HOME 先 prepare，逐条运行字幕中的操作并读回原 .zshrc。播放器旁已说明 prepare 前置步骤。"}
    manifest["ui_reviews"] = [{"checked_at": records[-1]["captured_at"], "ui_source_sha256": ui_digest,
                               "scope": "Only the labelled CLI replay is reused; all native screenshots were replaced.",
                               "tool": "scripts/capture-media.py", "unchanged": True, "video_sha256": replay["video_sha256"]}]
    manifest_path.write_text(json.dumps(manifest, ensure_ascii=False, indent=2) + "\n")
    print(json.dumps({"ok": True, "version": version, "files": [r["file"] for r in records]}, ensure_ascii=False))
    return 0


if __name__ == "__main__":
    sys.exit(main())
