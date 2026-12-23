"""The window's upgrade helper (replace.sh in AppLifecycleUI.swift) when it stops before the swap.

The script is taken out of the Swift source and run in a temporary directory on ad-hoc signed stand-in bundles, with
`open` replaced by a recorder: nothing is compiled, no App is opened, /Applications and the Trash are not touched.
"""
import os
from pathlib import Path
import plistlib
import re
import shutil
import subprocess
import tempfile
import textwrap
import unittest

ROOT = Path(__file__).resolve().parents[1]
IDENTIFIER = "test.tianli.mackit.upgrade"


def helper(opener):
    source = (ROOT / "macos/Sources/AppLifecycleUI.swift").read_text(encoding="utf-8")
    body = re.search(r'let body = """\n(        #!/bin/bash\n.*?)\n        """', source, re.S).group(1)
    assert "\\" not in body, "the script now holds Swift escapes; undo them here"
    return textwrap.dedent(body).replace("/usr/bin/open", str(opener)) + "\n"


def bundle(path, build):
    (path / "Contents/MacOS").mkdir(parents=True)
    shutil.copyfile("/usr/bin/true", path / "Contents/MacOS/Fixture")
    (path / "Contents/MacOS/Fixture").chmod(0o755)
    (path / "Contents/Info.plist").write_bytes(plistlib.dumps({
        "CFBundleIdentifier": IDENTIFIER, "CFBundleExecutable": "Fixture", "CFBundlePackageType": "APPL",
        "CFBundleShortVersionString": "1.0", "CFBundleVersion": str(build)}))
    subprocess.run(["/usr/bin/codesign", "--force", "--sign", "-", str(path)], check=True, capture_output=True, timeout=60)


class UpgradeHelper(unittest.TestCase):
    def setUp(self):
        temp = tempfile.TemporaryDirectory(prefix="mackit-upgrade-")
        self.addCleanup(temp.cleanup)
        self.root = Path(temp.name).resolve()
        self.target = self.root / "installed/Fixture.app"
        self.task = self.root / "app-upgrade-0F0F"
        self.source = self.task / "expanded/Fixture.app"
        bundle(self.target, 1)
        bundle(self.source, 2)
        self.opened = self.root / "opened"
        self.opener = self.root / "opener"
        self.opener.write_text(f'#!/bin/bash\nprintf "%s\\n" "$*" >> "{self.opened}"\n')
        self.opener.chmod(0o755)

    def run_helper(self, relaunch, first_install="0"):
        script = self.task / "replace.sh"
        script.write_text(helper(self.opener), encoding="utf-8")
        done = subprocess.run(["/bin/bash", str(script), "0", str(self.source), str(self.target), str(self.task),
                               str(self.root / "backups/Fixture.app"), relaunch, IDENTIFIER, "1.0", "2",
                               str(self.root / "trash"), first_install, "0", "", ""], capture_output=True, text=True, timeout=60)
        build = plistlib.loads((self.target / "Contents/Info.plist").read_bytes())["CFBundleVersion"]
        opened = self.opened.read_text().splitlines() if self.opened.exists() else []
        return done.returncode, sorted(p.name for p in self.target.parent.iterdir()), build, opened

    def spoil(self):
        with (self.source / "Contents/Info.plist").open("ab") as f:
            f.write(b"\n")  # the copy no longer matches its signature

    def test_a_copy_that_fails_verification_reopens_the_old_app(self):
        self.spoil()
        self.assertEqual(self.run_helper("1"), (1, ["Fixture.app"], "1", [f"-g -j {self.target}"]))

    def test_an_app_that_was_not_running_stays_closed(self):
        self.spoil()
        self.assertEqual(self.run_helper("0"), (1, ["Fixture.app"], "1", []))

    def test_a_copy_that_stops_halfway_reopens_the_old_app(self):
        if os.geteuid() == 0:
            self.skipTest("root reads any file")
        (self.source / "Contents/unreadable").write_text("x")
        (self.source / "Contents/unreadable").chmod(0)
        status, names, build, opened = self.run_helper("1")
        self.assertNotEqual(status, 0)
        self.assertEqual((names, build, opened), (["Fixture.app"], "1", [f"-g -j {self.target}"]))

    def test_a_finished_upgrade_is_left_alone(self):
        self.assertEqual(self.run_helper("0"), (0, ["Fixture.app"], "2", []))

    def test_nothing_is_moved_into_an_app_that_appeared_during_a_first_install(self):
        self.assertEqual(self.run_helper("0", first_install="1"), (1, ["Fixture.app"], "1", []))
        self.assertEqual([p.name for p in self.target.iterdir()], ["Contents"])

    def test_a_copy_that_is_not_this_upgrade_is_left_alone(self):
        foreign = self.target.with_name("Fixture.upgrade-app-upgrade-0F0F.app")
        foreign.mkdir()
        self.assertEqual(self.run_helper("0"), (1, ["Fixture.app", foreign.name], "1", []))


if __name__ == "__main__":
    unittest.main()
