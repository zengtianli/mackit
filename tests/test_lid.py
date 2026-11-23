"""mackit lid: the lid sleep setting and the MacKit Lid menu bar icon.

pmset and launchctl writes never run here: sandbox homes for the command, a stubbed runner for the real-HOME path.
"""
import json, plistlib, subprocess, sys, tempfile, unittest
from pathlib import Path
from unittest import mock

ROOT = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(ROOT))
from mackit import lid  # noqa: E402

AIR_SETTINGS = "System-wide power settings:\n SleepDisabled\t\t1\nCurrently in use:\n standby              1\n"
AIR_BATTERY = "Now drawing from 'Battery Power'\n -InternalBattery-0 (id=23593059)\t44%; discharging; 1:33 remaining present: true\n"
MINI_SETTINGS = "System-wide power settings:\n SleepDisabled\t\t0\nCurrently in use:\n"
MINI_BATTERY = "Now drawing from 'AC Power'\n"


class Done:
    def __init__(self, code=0, out="", err=""):
        self.returncode, self.stdout, self.stderr = code, out, err


class LidTests(unittest.TestCase):
    def setUp(self):
        self.temp = tempfile.TemporaryDirectory(prefix="mackit-lid-")
        self.home = Path(self.temp.name)

    def tearDown(self):
        self.temp.cleanup()

    def cli(self, *args, code=0):
        r = subprocess.run([sys.executable, str(ROOT / "bin/mackit"), "--home", str(self.home), *args, "--json"],
                           capture_output=True, text=True, timeout=60)
        self.assertEqual(r.returncode, code, r.stdout + r.stderr)
        return json.loads(r.stdout)

    def test_parse_laptop_and_desktop(self):
        self.assertEqual(lid.parse(AIR_SETTINGS, AIR_BATTERY), {"awake": True, "power": "battery", "percent": 44, "battery": True})
        self.assertEqual(lid.parse(MINI_SETTINGS, MINI_BATTERY), {"awake": False, "power": "ac", "percent": None, "battery": False})
        self.assertIn("开", lid.sentence(lid.parse(AIR_SETTINGS, AIR_BATTERY)))

    def test_sandbox_never_changes_sleep(self):
        for action in ("on", "off", "toggle"):
            out = self.cli("lid", action, code=1)
            self.assertEqual(out["error"]["code"], "isolated_home")

    def test_status_reads_this_mac(self):
        out = self.cli("lid", "status")
        self.assertIn(out["lid"]["power"], ("ac", "battery", "other", "unknown"))
        self.assertFalse(out["lid"]["menubar"]["enabled"])

    def test_sandbox_menubar_writes_only_its_own_agent(self):
        out = self.cli("lid", "menubar", "on")["menubar"]
        plist = self.home / "Library/LaunchAgents/cyou.tianli.mackit.lid.plist"
        self.assertEqual(Path(out["plist"]), plist)
        self.assertTrue(out["enabled"])
        self.assertFalse(out["loaded"] or out["running"], "a sandbox starts nothing")
        job = plistlib.loads(plist.read_bytes())
        self.assertEqual(job["Label"], "cyou.tianli.mackit.lid")
        self.assertTrue(job["RunAtLoad"])
        self.assertTrue(job["ProgramArguments"][0].endswith("Contents/Helpers/MacKit Lid.app/Contents/MacOS/MacKitLid"))
        self.assertFalse(self.cli("lid", "menubar", "off")["menubar"]["enabled"])
        self.assertFalse(plist.exists())

    def test_real_home_switch_runs_exactly_the_allowed_command(self):
        calls = []

        def runner(args, timeout=15):
            calls.append(args)
            if args[0] == "/usr/bin/sudo":
                return Done()
            return Done(out=AIR_SETTINGS if args == [lid.PMSET, "-g"] else AIR_BATTERY)

        with mock.patch.object(lid, "_run", runner), mock.patch.object(lid, "isolated", lambda home: False):
            self.assertTrue(lid.set_awake(self.home, True)["awake"])
        self.assertEqual(calls[0], ["/usr/bin/sudo", "-n", "/usr/bin/pmset", "-a", "disablesleep", "1"])
        self.assertEqual(calls[1], ["/usr/bin/notifyutil", "-p", "cyou.tianli.mackit.lid"], "the icon hears about it at once")
        self.assertIn("disablesleep 1", lid.SUDO_RULE)
        self.assertIn("disablesleep 0", lid.SUDO_RULE)

    def test_missing_sudo_rule_says_what_to_add(self):
        with mock.patch.object(lid, "_run", lambda args, timeout=15: Done(1, "", "sudo: a password is required")), \
             mock.patch.object(lid, "isolated", lambda home: False):
            with self.assertRaises(lid.LidError) as caught:
                lid.set_awake(self.home, False)
        self.assertEqual(caught.exception.code, "sudo_required")
        self.assertIn(lid.SUDO_RULE, str(caught.exception))

    def test_real_home_menubar_refuses_without_helper_or_lid(self):
        runner = lambda args, timeout=15: Done(out=MINI_SETTINGS if args == [lid.PMSET, "-g"] else MINI_BATTERY)
        helper = self.home / "MacKitLid"
        with mock.patch.object(lid, "_run", runner), mock.patch.object(lid, "isolated", lambda home: False), \
             mock.patch.object(lid, "helper", lambda: helper):
            with self.assertRaises(lid.LidError) as caught:
                lid.set_menubar(self.home, True)
            self.assertEqual(caught.exception.code, "helper_missing")
            helper.write_text("")
            with self.assertRaises(lid.LidError) as caught:
                lid.set_menubar(self.home, True)
            self.assertEqual(caught.exception.code, "no_lid")
        self.assertFalse(lid.agent(self.home).exists())

    def test_helper_ships_inside_the_app(self):
        info = plistlib.loads((ROOT / "macos/LidBar/Info.plist").read_bytes())
        self.assertEqual(info["CFBundleIdentifier"], "cyou.tianli.mackit.lid")
        self.assertTrue(info["LSUIElement"])
        self.assertEqual(info["CFBundleExecutable"], Path(lid.HELPER).name)
        build = (ROOT / "scripts/build-app.sh").read_text()
        self.assertIn("macos/LidBar/*.swift", build)
        self.assertIn('Contents/Helpers/MacKit Lid.app', build)
        source = (ROOT / "macos/LidBar/main.swift").read_text()
        self.assertIn('"lid", on ? "on" : "off", "--json"', source, "the icon switches through the same command")
        self.assertIn("Resources/core/bin/mackit", source)
        self.assertIn('notify_register_dispatch("cyou.tianli.mackit.lid"', source)


if __name__ == "__main__":
    unittest.main()
