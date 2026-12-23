"""Import genuine exported settings in disposable homes; MACKIT_APP selects the frozen bundle CLI."""
import json
import os
from pathlib import Path
import struct
import subprocess
import sys
import tempfile
import unittest
import uuid
import zipfile
import zlib

ROOT = Path(__file__).resolve().parents[1]
VALUES = {"file.0.profile": "developer", "file.0.components": ["zsh"]}
SETTINGS = {"version": 1, "product": "cyou.tianli.mackit", "values": VALUES}


def stored_rar(filename, data):
    """RAR 4 stored member, generated from this test's own settings without a RAR license."""
    def block(kind, flags, fields):
        header = struct.pack("<BHH", kind, flags, 7 + len(fields)) + fields
        return struct.pack("<H", zlib.crc32(header) & 0xffff) + header

    name = filename.encode("ascii")
    fields = struct.pack("<IIBIIBBHI", len(data), len(data), 3, zlib.crc32(data), 0,
                         20, 0x30, len(name), 0o100644) + name
    return (b"Rar!\x1a\x07\x00" + block(0x73, 0, bytes(6)) +
            block(0x74, 0x8000, fields) + data + block(0x7b, 0x4000, b""))


class ImportForms(unittest.TestCase):
    def setUp(self):
        temp = tempfile.TemporaryDirectory(prefix="mackit-import-forms-")
        self.addCleanup(temp.cleanup)
        self.root = Path(temp.name).resolve()
        self.home = self.root / "empty-home"
        self.home.mkdir()
        self.support = self.root / "support"
        suite = "test.tianli.mackit.forms." + uuid.uuid4().hex
        self.addCleanup(subprocess.run, ["/usr/bin/defaults", "delete", suite],
                        timeout=10, capture_output=True)
        bundle = os.environ.get("MACKIT_APP") or os.environ.get("SOP_INSTALLED_APP")
        if bundle:
            app = Path(bundle).resolve()
            engine = app / "Contents/Resources/core/bin/mackit"
            native = app / "Contents/MacOS/MacKit"
            self.assertTrue(engine.is_file() and native.is_file(), "Incomplete MacKit bundle: " + str(app))
            self.engine = [str(engine)]
        else:
            self.engine = [sys.executable, "-B", str(ROOT / "bin/mackit")]
            native = os.environ.get("MACKIT_NATIVE") or "/Applications/MacKit.app/Contents/MacOS/MacKit"
        self.env = dict(os.environ, MACKIT_NATIVE=str(native),
                        APP_LIFECYCLE_SUPPORT_DIR=str(self.support), APP_LIFECYCLE_CLOUD_DIR=str(self.root / "cloud"),
                        MACKIT_LIFECYCLE_SUITE=suite, PYTHONDONTWRITEBYTECODE="1")
        self.folder = self.root / "同事的设置"
        self.folder.mkdir()
        self.document = self.folder / "工作设置.json"
        sender = self.root / "sender"
        sender.mkdir()
        command = [*self.engine, "--home", str(sender)]
        for operation in (["select", "--profile", "developer", "--components", "zsh"],
                          ["config", "export", "-o", str(self.document)]):
            result = subprocess.run([*command, *operation, "--json"], env=self.env,
                                    capture_output=True, text=True, timeout=30)
            self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
        self.assertEqual(json.loads(self.document.read_bytes()), SETTINGS)

    def call(self, *args, success=True):
        result = subprocess.run([*self.engine, "--home", str(self.home),
                                 "import", *map(str, args), "--json"], capture_output=True, env=self.env,
                                timeout=45, text=True)
        if success is not None:
            self.assertEqual(result.returncode == 0, success, result.stdout + result.stderr)
        response = json.loads(result.stdout)
        self.assertIs(response["ok"], result.returncode == 0)
        return response

    @property
    def selected(self):
        return self.home / ".config/mackit/portable-preferences.json"

    def roundtrip(self, source, fmt, name):
        self.assertFalse(any(self.home.iterdir()))
        preview = self.call("preview", source)
        self.assertFalse(any(self.home.iterdir()))
        self.assertFalse(self.support.exists())
        self.assertEqual((preview["kind"], preview["formats"]), ("settings", [fmt]))
        self.assertEqual(len(preview["files"]), 1)
        self.assertEqual(Path(preview["files"][0]).name, name)
        before = source.read_bytes() if source.is_file() else None
        self.assertTrue(self.call("apply", source, "--token", preview["token"])["imported"])
        self.assertEqual(json.loads(self.selected.read_bytes()), {"profile": "developer", "components": ["zsh"]})
        if before is not None:
            self.assertEqual(source.read_bytes(), before)
        return preview

    def test_portable_document(self):
        self.roundtrip(self.document, "file", self.document.name)

    def test_folder_skips_unrelated_material(self):
        (self.folder / "说明.txt").write_text("这份说明不用导入配置")
        preview = self.roundtrip(self.folder, "folder", self.document.name)
        self.assertIn("说明.txt", preview["skipped"])

    def test_zip(self):
        archive = self.root / "设置.zip"
        with zipfile.ZipFile(archive, "w", zipfile.ZIP_DEFLATED) as output:
            output.write(self.document, self.document.name)
        self.roundtrip(archive, "zip", self.document.name)

    def test_finder_wrapped_zip(self):
        (self.folder / ".DS_Store").write_bytes(b"metadata")
        # Finder delegates its enclosing folder/resource-fork layout to ditto.
        archive = self.root / "访达压缩.zip"
        subprocess.run(["/usr/bin/ditto", "-c", "-k", "--sequesterRsrc", "--keepParent", self.folder, archive],
                       check=True, capture_output=True, timeout=10)
        preview = self.roundtrip(archive, "zip", self.document.name)
        self.assertEqual(preview["files"], [self.folder.name + "/" + self.document.name])
        self.assertTrue(any(path.endswith("/.DS_Store") for path in preview["skipped"]))

    def test_windows_gbk_zip(self):
        archive = self.root / "Windows.zip"
        subprocess.run(["/usr/bin/bsdtar", "-c", "--format", "zip", "--options",
                        "zip:compression=store,zip:hdrcharset=CP936", "-f", archive, self.document.name],
                       cwd=self.folder, capture_output=True, check=True, timeout=10)
        with zipfile.ZipFile(archive) as original:
            entry, = original.infolist()
            self.assertFalse(entry.flag_bits & 0x800)
            self.assertEqual(entry.filename.encode("cp437"), self.document.name.encode("gbk"))
        self.roundtrip(archive, "zip", self.document.name)

    def test_7z(self):
        archive = self.root / "设置.7z"
        subprocess.run(["/usr/bin/bsdtar", "-c", "--format", "7zip", "-f", archive, self.document.name],
                       cwd=self.folder, capture_output=True, check=True, timeout=10)
        self.roundtrip(archive, "7z", self.document.name)

    def test_rar(self):
        archive = self.root / "设置.rar"
        archive.write_bytes(stored_rar("settings.json", self.document.read_bytes()))
        extracted = subprocess.run(["/usr/bin/bsdtar", "-xOf", archive, "settings.json"],
                                   capture_output=True, check=True, timeout=10)
        self.assertEqual(extracted.stdout, self.document.read_bytes())
        self.roundtrip(archive, "rar", "settings.json")

    def test_loose_materials_renamed_replaced_and_backed_up(self):
        first = self.root / "说明.txt"
        second = self.root / "设置说明.md"
        first.write_text("第一版")
        second.write_text("# 设置文件清单")
        preview = self.call("preview", first, second)
        self.assertFalse(any(self.home.iterdir()))
        self.assertEqual(preview["kind"], "materials")
        self.assertCountEqual(preview["files"], [first.name, second.name])
        result = self.call("apply", first, second, "--token", preview["token"], "--name", "组内资料")
        dest = Path(result["destination"])
        self.assertTrue(dest.is_relative_to(self.home))
        self.assertEqual(dest.name, "组内资料")
        self.assertIsNone(result["backup"])
        self.assertEqual((dest / first.name).read_text(), first.read_text())
        self.assertEqual((dest / second.name).read_text(), second.read_text())
        first.write_text("第二版")
        preview = self.call("preview", first)
        result = self.call("apply", first, "--token", preview["token"], "--name", "组内资料")
        backup = Path(result["backup"])
        self.assertTrue(backup.is_relative_to(self.home))
        self.assertEqual((backup / first.name).read_text(), "第一版")
        self.assertEqual((backup / second.name).read_text(), second.read_text())
        self.assertEqual((dest / first.name).read_text(), "第二版")
        self.assertFalse((dest / second.name).exists())

    def test_stale_preview_and_ambiguous_folder_leave_home_empty(self):
        preview = self.call("preview", self.document)
        self.document.write_text(json.dumps(SETTINGS, indent=2))
        self.call("apply", self.document, "--token", preview["token"], success=False)
        (self.folder / "other.json").write_bytes(self.document.read_bytes())
        self.call("preview", self.folder, success=False)
        self.assertFalse(any(self.home.iterdir()))

    def test_previous_selection_is_backed_up_by_native_import(self):
        self.selected.parent.mkdir(parents=True)
        old = b'{"profile":"tianli","components":["tmux"]}'
        self.selected.write_bytes(old)
        preview = self.call("preview", self.document)
        self.assertEqual(self.selected.read_bytes(), old)
        self.call("apply", self.document, "--token", preview["token"])
        self.assertEqual(json.loads(self.selected.read_bytes()), {"profile": "developer", "components": ["zsh"]})
        backups = list(self.support.glob("**/Backups/*/file-0.json"))
        self.assertEqual([path.read_bytes() for path in backups], [old])

    def test_corrupt_archive_and_invalid_import_preserve_settings(self):
        self.roundtrip(self.document, "file", self.document.name)
        before = self.selected.read_bytes()
        archive = self.root / "partial.zip"
        archive.write_bytes(b"PK")
        self.call("preview", archive, success=False)
        self.document.write_text(json.dumps(dict(SETTINGS, version=77)))
        # Preview may reject an unsupported envelope itself, or the native import transaction may reject it.
        preview = self.call("preview", self.document, success=None)
        if preview["ok"]:
            self.assertEqual(preview["kind"], "settings")
            self.call("apply", self.document, "--token", preview["token"], success=False)
        self.assertEqual(self.selected.read_bytes(), before)


class DamagedZip(unittest.TestCase):
    """The directory of the archive is fine, a member's data is not: one JSON answer, no traceback."""

    def test_each_compression_answers_in_json(self):
        with tempfile.TemporaryDirectory(prefix="mackit-damaged-zip-") as temp:
            home = Path(temp, "home")
            home.mkdir()
            for method in (zipfile.ZIP_STORED, zipfile.ZIP_DEFLATED, zipfile.ZIP_BZIP2, zipfile.ZIP_LZMA):
                with self.subTest(method=method):
                    archive = Path(temp, f"{method}.zip")
                    with zipfile.ZipFile(archive, "w", method) as output:
                        output.writestr("a.txt", bytes(range(256)) * 40)
                    data = bytearray(archive.read_bytes())
                    start = 30 + len("a.txt") + 12  # past the local header and the stream's own first bytes
                    data[start:start + 10] = b"\xff" * 10
                    archive.write_bytes(data)
                    result = subprocess.run([sys.executable, "-B", str(ROOT / "bin/mackit"), "--home", str(home),
                                             "import", "preview", str(archive), "--json"],
                                            capture_output=True, text=True, timeout=45)
                    self.assertEqual(result.returncode, 1, result.stderr)
                    self.assertIs(json.loads(result.stdout or "{}").get("ok"), False, result.stderr)
                    self.assertNotIn("Traceback", result.stderr)
            self.assertFalse(any(home.iterdir()))


if __name__ == "__main__":
    unittest.main()
