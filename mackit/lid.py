"""Lid sleep: does closing the lid put this Mac to sleep (pmset disablesleep), and the MacKit Lid menu bar icon.

Reads: `pmset -g` (SleepDisabled) and `pmset -g batt` (power source, battery). Read-only, fine on any --home.
Writes: `sudo -n /usr/bin/pmset -a disablesleep 0|1`. It is a whole-Mac setting, so a sandbox --home never
changes it; it needs a passwordless sudo rule for exactly those two commands (SUDO_RULE).
Menu bar: a LaunchAgent (~/Library/LaunchAgents/cyou.tianli.mackit.lid.plist) starts the helper inside the
App (Contents/Helpers/MacKit Lid.app) at login. A sandbox gets the plist in its own Library and nothing is started.
The helper switches through this module (`mackit lid on|off`), so the window, the icon and an agent share one path.
"""
import os, plistlib, re, subprocess, sys
from pathlib import Path

PMSET = "/usr/bin/pmset"
LAUNCHCTL = "/bin/launchctl"
LABEL = "cyou.tianli.mackit.lid"
# Posted after every switch (notifyutil -p): the icon refreshes at once. powerd writes its plist late and not every
# time (11-23: seconds later, two quick switches in one write), so the plist watch only catches other tools, late.
NOTIFY = "cyou.tianli.mackit.lid"
HELPER = "Contents/Helpers/MacKit Lid.app/Contents/MacOS/MacKitLid"
INSTALLED_APP = Path("/Applications/MacKit.app")
SUDO_RULE = "%admin ALL=(root) NOPASSWD: /usr/bin/pmset -a disablesleep 0, /usr/bin/pmset -a disablesleep 1"
SUDO_HINT = ("切换需要一条免密 sudo 规则，只放行这两条命令。用 sudo visudo -f /etc/sudoers.d/mackit-lid 写入：\n" + SUDO_RULE)


class LidError(ValueError):
    def __init__(self, code, message):
        super().__init__(message)
        self.code = code


def isolated(home):
    return home.resolve() != Path.home().resolve()


def _run(args, timeout=15):
    return subprocess.run(args, capture_output=True, text=True, timeout=timeout)


def parse(settings, battery):
    """pmset -g and pmset -g batt text → the lid state. A Mac without a battery (no lid) reports battery False."""
    sleep = re.search(r"SleepDisabled\s+(\d)", settings)
    source = re.search(r"drawing from '([^']+)'", battery)
    percent = re.search(r"InternalBattery[^\n]*?\s(\d+)%", battery)
    return {
        "awake": bool(sleep and sleep.group(1) == "1"),
        "power": {"AC Power": "ac", "Battery Power": "battery"}.get(source.group(1), "other") if source else "unknown",
        "percent": int(percent.group(1)) if percent else None,
        "battery": percent is not None,
    }


def state():
    return parse(_run([PMSET, "-g"]).stdout, _run([PMSET, "-g", "batt"]).stdout)


def set_awake(home, on):
    """on=True: keep running with the lid closed; False: the macOS default (sleep when it closes)."""
    if isolated(home):
        raise LidError("isolated_home", "演示目录不会改本机的睡眠设置。")
    r = _run(["/usr/bin/sudo", "-n", PMSET, "-a", "disablesleep", "1" if on else "0"])
    if r.returncode != 0:
        raise LidError("sudo_required", SUDO_HINT)
    _run(["/usr/bin/notifyutil", "-p", NOTIFY])
    return state()


def helper():
    """The helper of the App this command ships in; from a source checkout, the installed App's."""
    exe = Path(sys.executable).resolve()
    app = next((p for p in exe.parents if p.suffix == ".app"), None) if getattr(sys, "frozen", False) else None
    return (app or INSTALLED_APP) / HELPER


def agent(home):
    return home / "Library/LaunchAgents" / (LABEL + ".plist")


def _domain():
    return f"gui/{os.getuid()}"


def menubar_status(home):
    p, h = agent(home), helper()
    loaded = running = False
    if not isolated(home):
        r = _run([LAUNCHCTL, "print", f"{_domain()}/{LABEL}"])
        loaded = r.returncode == 0
        running = loaded and re.search(r"^\s*state = running", r.stdout, re.M) is not None
    return {"enabled": p.exists(), "loaded": loaded, "running": running,
            "plist": str(p), "helper": str(h), "helper_present": h.exists()}


def set_menubar(home, on):
    """on: write the LaunchAgent and start the helper now and at every login; off: stop it and remove the agent."""
    p, live = agent(home), not isolated(home)
    if live:
        _run([LAUNCHCTL, "bootout", f"{_domain()}/{LABEL}"])  # not loaded is fine
    if not on:
        p.unlink(missing_ok=True)
        return menubar_status(home)
    h = helper()
    if live and not h.exists():
        raise LidError("helper_missing", "没有找到菜单栏小程序：" + str(h) + "。先装好 MacKit.app。")
    if live and not state()["battery"]:
        raise LidError("no_lid", "这台 Mac 没有电池，也就没有盖子，不需要这个图标。")
    p.parent.mkdir(parents=True, exist_ok=True)
    p.write_bytes(plistlib.dumps({
        "Label": LABEL, "ProgramArguments": [str(h)], "RunAtLoad": True,
        "LimitLoadToSessionType": "Aqua", "ProcessType": "Interactive",
    }))
    if live:
        r = _run([LAUNCHCTL, "bootstrap", _domain(), str(p)])
        if r.returncode != 0:
            raise LidError("launchctl_failed", "launchctl bootstrap 失败：" + (r.stderr.strip() or str(r.returncode)))
    return menubar_status(home)


def sentence(s):
    lid = "合盖不睡眠：开（盖上继续运行）" if s["awake"] else "合盖不睡眠：关（盖上睡眠，系统默认）"
    power = {"ac": "插电", "battery": "电池"}.get(s["power"], "电源未知")
    if s["percent"] is not None:
        power += f" · {s['percent']}%"
    return lid + " · " + power
