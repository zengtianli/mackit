#!/usr/bin/env python3
"""MacKit 的核心承诺：这台 Mac 上真正生效的快捷键，在 MacKit 快捷键页都查得到，查到的也都还生效。

    scripts/promise.py [--self-test]

本人拿 MacKit 办的事：按键忘了、要加新键先看撞不撞，都去快捷键页（App）或 `mackit keys`
（Agent）查。快捷键页的内容来自两处：配置源里构建时生成的 data/keys.json（MacKit 自己的
组件），和各 App 在 ~/.config/mackit/keys.d/ 里登记的清单。前者改配置后不重新生成就会过时，
后者装机时登记的链接一旦指到已删的目录或改了名的 App，那款 App 的键就整份从页面上消失，
页面上不报错（只有没人跑的 `mackit doctor` 会说）。2026-12-09 Lumen 就是这样断过一次。

事实源（不经 MacKit，直接读这台 Mac 上各程序真正加载的那份文件，跟着 ~/.config 里的现行链接走）：
- 各 App 的登记：~/.config/mackit/keys.d/*.json 逐份读，链接断了的按文件名找这台 Mac 上装没装
  这款 App（/Applications 里同名或可执行文件同名），装着就是那款 App 的键丢了；没装（已撤下的 App）
  只记一笔“过时登记”，不算没兑现。反过来，装着的 App 自带键清单（Contents/Resources/keys.json）
  却没有任何一份登记对上它（名字或链接目标），也算这款 App 的键丢了。没带键清单、也从没登记过的
  App 查不出来（菜单快捷键要启动 App 才读得到），这是本检查的覆盖边界。
- skhd（窗口与动作键）：~/.config/skhd/skhdrc 每条绑定。
- Karabiner：~/.config/karabiner/karabiner.json 当前选中的配置里启用的每条规则映射，按“说明 + 触发键”
  两项比（触发键取 from 的 key_code / pointing_button 加 mandatory 修饰键，自己换算，不借 MacKit 的写法）。
- Hammerspoon：本人 10-06 起不用。进程不在时它不接任何键，生效的键就是 0 个，页上列着的都算“多的”；
  进程在时不核（要执行它的 Lua 才知道真绑了什么）。
- Keyboard Maestro：Keyboard Maestro Macros.plist 里启用的组、启用的宏的每个 HotKey 触发（自己按
  Carbon 键码和修饰位换算成键）；引擎进程不在时生效的键是 0 个。
- Ghostty：~/.config/ghostty/config 及它 config-file 引入的文件里每条 keybind。
- tmux：~/.tmux.conf 及 source-file 引入的文件里每条 bind。
- zsh：~/.zshrc 指的配置源 components/zsh 与 ~/.config/mackit 下 zsh 文件里每条 bindkey -M。
- yazi：~/.config/yazi/keymap.toml 每条带 on 的按键。
不核：Neovim（要执行本人的 Lua 配置才知道真生效的键，会动插件；页上约一半的行是它）。

对的是产品给出的结果：装着的 MacKit 命令 `mackit keys --json`（App 快捷键页与它同一份数据）。
两边按组件逐个比按键（各登记清单按“组件、按键、说明”三项比），缺的（生效了、页面查不到）
和多的（页面上有、已不生效）都算。

只读：只跑 `mackit keys --json` 和 pgrep，只读上面这些文件和 /Applications 里各 App 的 Info.plist；
不写任何文件、不改配置、不启动 App。

退出码 0 兑现、1 没兑现、2 判断不了（MacKit 命令不在、读不出结果）。最后一行只有数量和时间。
由 ~/Dev/tools/dev/lib/tools/macapp/promise.py 每天和登录后跑；两台 Mac 各有一份配置，两台都查。
"""
import glob
import json
import os
import plistlib
import re
import shutil
import subprocess
import sys
import time
import tomllib
from collections import Counter
from pathlib import Path

os.environ.pop("TZ", None)   # 终端常带 TZ=America/Los_Angeles，系统是 +08：给人看的时间按系统时区
time.tzset()

HOME = Path.home()
CONFIG = HOME / ".config"
MACKIT_CONFIG = Path(os.environ.get("XDG_CONFIG_HOME") or CONFIG) / "mackit"
KEYS_D = MACKIT_CONFIG / "keys.d"
APP_DIRS = (Path("/Applications"), HOME / "Applications")
MACKIT = shutil.which("mackit") or "/Applications/MacKit.app/Contents/Resources/core/bin/mackit"
TEMP_PREFIXES = ("/private/tmp/", "/tmp/", "/private/var/folders/", "/var/folders/", str(HOME / "Dev/worktrees") + "/")
SHOWN = 12   # 明细里每类最多列几条


def squash(text):
    return " ".join(str(text).split())


# ---------------------------------------------------------------- 事实源：各程序真正加载的文件

def registrations():
    """keys.d 下每份登记：{name, path, state: ok|lost|retired|bad, rows, target, temp}。"""
    out = []
    for path in sorted(KEYS_D.glob("*.json")):
        item = {"name": path.stem, "path": path, "rows": [], "target": None, "temp": False}
        if path.is_symlink():
            target = os.readlink(path)
            item["target"] = target
            item["temp"] = str(Path(target)).startswith(TEMP_PREFIXES)
        if not path.exists():
            item["state"] = "lost" if installed_app(path.stem, item["target"]) else "retired"
            out.append(item)
            continue
        try:
            data = json.loads(path.read_text())
        except (OSError, ValueError):
            item["state"] = "bad"
            out.append(item)
            continue
        rows = [r for r in data if isinstance(r, dict)] if isinstance(data, list) else []
        item["state"] = "ok" if isinstance(data, list) else "bad"
        item["rows"] = [(squash(r.get("component", "")), squash(r.get("key", "")), squash(r.get("description", "")))
                        for r in rows if all(isinstance(r.get(k), str) for k in ("component", "key", "description"))]
        item["invalid"] = len(rows) - len(item["rows"]) + (len(data) - len(rows) if isinstance(data, list) else 0)
        out.append(item)
    return out


def _names(app):
    """一个 .app 可能叫的名字（小写）：显示名“Brief · 章法”的前半、可执行文件名、bundle ID 末段。"""
    names = {app.stem.lower(), app.stem.split(" · ")[0].strip().lower()}
    try:
        info = plistlib.loads((app / "Contents/Info.plist").read_bytes())
        for key in ("CFBundleExecutable", "CFBundleName"):
            if isinstance(info.get(key), str):
                names.add(info[key].lower())
        if isinstance(info.get("CFBundleIdentifier"), str):
            names.add(info["CFBundleIdentifier"].rsplit(".", 1)[-1].lower())
    except (OSError, ValueError, plistlib.InvalidFileException):
        pass
    return names


_APPS = None


def installed_app(stem, target):
    """断了链的登记，它那款 App 这台 Mac 上还装着吗（装着就是键丢了，没装就是过时登记）。"""
    global _APPS
    if _APPS is None:
        _APPS = []
        for folder in APP_DIRS:
            _APPS += [_names(Path(p)) for p in glob.glob(str(folder / "*.app"))]
    wanted = {stem.lower()}
    match = re.search(r"/([^/]+)\.app/", target or "")
    if match:
        wanted.add(match.group(1).split(" · ")[0].strip().lower())
    return any(wanted & names for names in _APPS)


def unregistered_apps(regs):
    """装着、自带 Contents/Resources/keys.json、却没有任何 keys.d 登记对上它的 App（按 .app 名排序）。"""
    targets = set()
    names = set()
    for reg in regs:
        names.add(reg["name"].lower())
        try:
            targets.add(reg["path"].resolve())
        except OSError:
            pass
    out = []
    for folder in APP_DIRS:
        for app in sorted(glob.glob(str(folder / "*.app"))):
            manifest = Path(app) / "Contents/Resources/keys.json"
            if not manifest.is_file():
                continue
            if manifest.resolve() in targets or (_names(Path(app)) & names):
                continue
            out.append(Path(app).stem)
    return out


def skhd_keys():
    path = CONFIG / "skhd/skhdrc"
    if not path.exists():
        path = HOME / ".skhdrc"
    keys = []
    for line in path.read_text().splitlines():
        text = line.strip()
        if not text or text.startswith("#") or ":" not in text or text.startswith(".") or text.startswith("::"):
            continue
        keys.append(squash(text.split(":", 1)[0]))
    return keys


KARABINER_MOD = {"command": "cmd", "left_command": "cmd", "right_command": "right-cmd", "control": "ctrl",
                 "left_control": "ctrl", "right_control": "right-ctrl", "option": "alt", "left_option": "alt",
                 "right_option": "right-alt", "shift": "shift", "left_shift": "shift", "right_shift": "right-shift",
                 "fn": "fn", "cmd": "cmd", "ctrl": "ctrl", "alt": "alt", "opt": "alt", "left-cmd": "cmd"}
KARABINER_KEY = {"semicolon": ";", "quote": "'", "comma": ",", "period": ".", "slash": "/", "backslash": "\\",
                 "open_bracket": "[", "close_bracket": "]", "hyphen": "-", "equal_sign": "=",
                 "grave_accent_and_tilde": "`", "spacebar": "space", "return_or_enter": "return",
                 "delete_or_backspace": "delete", "left_arrow": "left", "right_arrow": "right", "up_arrow": "up",
                 "down_arrow": "down"}


def karabiner_trigger(source):
    """Karabiner 的 from（dict）或页上的键（"cmd+shift+c" 或 from 的 JSON 原文）→ 可比的一组记号。"""
    if isinstance(source, str) and source.strip().startswith("{"):
        source = json.loads(source)
    if isinstance(source, dict):
        mods = (source.get("modifiers") or {}).get("mandatory") or []
        tokens = [KARABINER_MOD.get(m, m.replace("_", "-")) for m in mods]
        if "key_code" in source:
            key = source["key_code"]
            tokens.append(KARABINER_KEY.get(key, key.replace("_", "-")))
        elif "pointing_button" in source:
            tokens.append(source["pointing_button"])
        elif "consumer_key_code" in source:
            tokens.append(source["consumer_key_code"].replace("_", "-"))
        return "+".join(sorted(tokens))
    parts = [t.strip() for t in str(source).split("+") if t.strip()]
    if not parts:
        return ""
    *mods, key = parts
    tokens = [KARABINER_MOD.get(m, m) for m in mods] + [KARABINER_KEY.get(key, key.replace("_", "-"))]
    return "+".join(sorted(tokens))


def karabiner_names():
    """当前选中的配置里启用的规则：每条映射一项“说明 | 触发键”（说明取映射自己的，没有就用规则的）。"""
    data = json.loads((CONFIG / "karabiner/karabiner.json").read_text())
    profiles = data.get("profiles") or []
    chosen = [p for p in profiles if p.get("selected")] or profiles[:1]
    names = []
    for profile in chosen:
        for rule in (profile.get("complex_modifications") or {}).get("rules", []):
            if rule.get("enabled", True) is False:
                continue
            for mapping in rule.get("manipulators", []):
                names.append(squash(mapping.get("description") or rule.get("description", "")) + " | "
                             + karabiner_trigger(mapping.get("from") or {}))
    return names


GHOSTTY_PREFIXES = ("global:", "all:", "unconsumed:", "performable:")


def ghostty_combo(text):
    text = squash(text)
    changed = True
    while changed:
        changed = False
        for prefix in GHOSTTY_PREFIXES:
            if text.startswith(prefix):
                text, changed = text[len(prefix):], True
    return text


def ghostty_keys():
    roots = [CONFIG / "ghostty/config", HOME / "Library/Application Support/com.mitchellh.ghostty/config"]
    seen, keys, queue = set(), [], [p for p in roots if p.exists()]
    while queue:
        path = queue.pop(0)
        real = path.resolve()
        if real in seen or not path.exists():
            continue
        seen.add(real)
        for line in path.read_text().splitlines():
            name, sep, value = line.partition("=")
            name, value = name.strip(), value.strip()
            if not sep or name.startswith("#"):
                continue
            if name == "config-file":
                ref = value.strip('"').removeprefix("?")
                ref_path = Path(os.path.expanduser(ref))
                queue.append(ref_path if ref_path.is_absolute() else path.parent / ref_path)
            elif name == "keybind" and "=" in value:
                keys.append(ghostty_combo(value.split("=", 1)[0]))
    return keys


def tmux_keys():
    seen, keys, queue = set(), [], [HOME / ".tmux.conf"] if (HOME / ".tmux.conf").exists() else [CONFIG / "tmux/tmux.conf"]
    while queue:
        path = queue.pop(0)
        if not path.exists() or path.resolve() in seen:
            continue
        seen.add(path.resolve())
        for line in path.read_text().splitlines():
            text = line.split(" #", 1)[0].strip()
            words = text.split()
            if not words:
                continue
            if words[0] in ("source-file", "source"):
                for ref in words[1:]:
                    if not ref.startswith("-"):
                        queue.append(Path(os.path.expanduser(ref.strip('"\''))))
            elif words[0] in ("bind", "bind-key"):
                rest, i = words[1:], 0
                while i < len(rest) and rest[i].startswith("-") and len(rest[i]) > 1:
                    i += 2 if rest[i] in ("-T", "-N") else 1
                if i < len(rest):
                    keys.append(rest[i])
    return keys


def zsh_files():
    root = None
    zshrc = HOME / ".zshrc"
    if zshrc.exists():
        match = re.search(r"^export MACKIT_ROOT=(\S+)", zshrc.read_text(), re.M)
        if match:
            root = Path(os.path.expanduser(match.group(1).strip('"\'')))
    files = sorted(glob.glob(str(root / "components/zsh/**/*.zsh"), recursive=True)) if root else []
    files += sorted(glob.glob(str(MACKIT_CONFIG / "*.zsh"))) + sorted(glob.glob(str(MACKIT_CONFIG / "shell/*.zsh")))
    return [Path(f) for f in files]


def zsh_keys():
    keys = []
    for path in zsh_files():
        try:
            text = path.read_text()
        except OSError:
            continue
        for line in text.splitlines():
            match = re.match(r"\s*bindkey\s+-M\s+\S+\s+(['\"])(.+?)\1\s+\S+", line)
            if match:
                keys.append(match.group(2))
    return keys


def yazi_keys():
    data = tomllib.loads((CONFIG / "yazi/keymap.toml").read_text())
    keys = []
    for group in data.values():
        if not isinstance(group, dict):
            continue
        for entries in group.values():
            if not isinstance(entries, list):
                continue
            for item in entries:
                if isinstance(item, dict) and "on" in item:
                    keys.append(" ".join(item["on"]) if isinstance(item["on"], list) else str(item["on"]))
    return keys


SKIP = "skip"   # 读法：这一类这台 Mac 上不核


def running(name):
    """进程按名字精确在不在（pgrep -x）；pgrep 本身出错就抛 OSError，让这一类记成读不出。"""
    done = subprocess.run(["pgrep", "-x", name], capture_output=True, text=True, timeout=10, stdin=subprocess.DEVNULL)
    if done.returncode not in (0, 1):
        raise OSError(f"pgrep {name}: {done.returncode}")
    return done.returncode == 0


def hammerspoon_keys():
    """Hammerspoon 不在运行就一个键都不接（生效 0 个）；在运行时不核。"""
    return SKIP if running("Hammerspoon") else []


KM_KEYCODES = {0: "a", 1: "s", 2: "d", 3: "f", 4: "h", 5: "g", 6: "z", 7: "x", 8: "c", 9: "v", 11: "b", 12: "q",
               13: "w", 14: "e", 15: "r", 16: "y", 17: "t", 18: "1", 19: "2", 20: "3", 21: "4", 22: "6", 23: "5",
               24: "=", 25: "9", 26: "7", 27: "-", 28: "8", 29: "0", 30: "]", 31: "o", 32: "u", 33: "[", 34: "i",
               35: "p", 36: "return", 37: "l", 38: "j", 39: "'", 40: "k", 41: ";", 42: "\\", 43: ",", 44: "/",
               45: "n", 46: "m", 47: ".", 48: "tab", 49: "space", 50: "`", 51: "delete", 53: "escape",
               96: "f5", 97: "f6", 98: "f7", 99: "f3", 100: "f8", 101: "f9", 103: "f11", 109: "f10", 111: "f12",
               118: "f4", 120: "f2", 122: "f1", 123: "left", 124: "right", 125: "down", 126: "up"}
KM_MODS = ((256, "cmd"), (512, "shift"), (2048, "alt"), (4096, "ctrl"))


def km_trigger(source):
    """KM 的 HotKey 触发（dict）或页上的键（"cmd+shift+tab"）→ 排好序的一组记号。"""
    if isinstance(source, dict):
        bits = int(source.get("Modifiers", 0))
        code = source.get("KeyCode")
        tokens = [name for bit, name in KM_MODS if bits & bit] + [KM_KEYCODES.get(code, f"keycode{code}")]
    else:
        tokens = [t.strip() for t in str(source).split("+") if t.strip()]
    return "+".join(sorted(tokens))


def km_keys():
    """KM 引擎在运行时，启用的组里启用的宏的每个热键触发；引擎不在就一个键都不接。"""
    path = HOME / "Library/Application Support/Keyboard Maestro/Keyboard Maestro Macros.plist"
    if not path.exists():
        return []
    data = plistlib.loads(path.read_bytes())
    if not running("Keyboard Maestro Engine"):
        return []
    keys = []
    for group in data.get("MacroGroups") or []:
        if not isinstance(group, dict) or group.get("IsActive", True) is False:
            continue
        for macro in group.get("Macros") or []:
            if not isinstance(macro, dict) or macro.get("IsActive", True) is False:
                continue
            for trigger in macro.get("Triggers") or []:
                if isinstance(trigger, dict) and trigger.get("MacroTriggerType") == "HotKey":
                    keys.append(km_trigger(trigger))
    return keys


# 组件名（产品里的 component）→ 读真实文件的办法、产品那一侧怎么取可比的那一项
LIVE = {
    "yabai": (skhd_keys, lambda r: squash(r["key"])),
    "karabiner": (karabiner_names, lambda r: squash(r.get("description", "")) + " | " + karabiner_trigger(r.get("key", ""))),
    "ghostty": (ghostty_keys, lambda r: ghostty_combo(r["key"])),
    "tmux": (tmux_keys, lambda r: r["key"]),
    "zsh": (zsh_keys, lambda r: r["key"]),
    "yazi": (yazi_keys, lambda r: r["key"]),
    "hammerspoon": (hammerspoon_keys, lambda r: squash(r["key"])),
    "keyboard-maestro": (km_keys, lambda r: km_trigger(r["key"])),
}
LABEL = {"yabai": "skhd", "karabiner": "Karabiner", "ghostty": "Ghostty", "tmux": "tmux", "zsh": "zsh", "yazi": "yazi",
         "hammerspoon": "Hammerspoon", "keyboard-maestro": "Keyboard Maestro"}


# ---------------------------------------------------------------- 产品给出的结果

def product_rows():
    try:
        done = subprocess.run([MACKIT, "keys", "--json"], capture_output=True, text=True, timeout=120,
                              cwd="/private/tmp", stdin=subprocess.DEVNULL)
        data = json.loads(done.stdout)
        return data["rows"] if data.get("ok") and isinstance(data.get("rows"), list) else None
    except (OSError, ValueError, KeyError, subprocess.TimeoutExpired):
        return None


# ---------------------------------------------------------------- 比对

def compare(rows, regs, live, unregistered=()):
    """rows：产品的行；regs：registrations()；live：{组件: [真实按键]}、{组件: None 读不出} 或 {组件: SKIP 不核}；
    unregistered：自带键清单却没登记的 App。"""
    result = {"registrations": {}, "components": {}, "unregistered": list(unregistered)}
    shown = Counter((squash(r.get("component", "")), squash(r.get("key", "")), squash(r.get("description", "")))
                    for r in rows)
    for reg in regs:
        missing = []
        if reg["state"] == "ok":
            want = Counter(reg["rows"])
            missing = sorted((want - shown).elements())
        result["registrations"][reg["name"]] = {"state": reg["state"], "keys": len(reg["rows"]), "missing": missing,
                                                "temp": reg["temp"], "invalid": reg.get("invalid", 0)}
    for comp, keys in live.items():
        if keys is None or keys == SKIP:
            result["components"][comp] = keys
            continue
        pick = LIVE[comp][1]
        page = Counter(pick(r) for r in rows if r.get("component") == comp and not (comp == "karabiner" and r.get("mode") == "disabled"))
        real = Counter(keys)
        result["components"][comp] = {"live": sum(real.values()), "page": sum(page.values()),
                                      "missing": sorted((real - page).elements()), "extra": sorted((page - real).elements())}
    return result


def verdict(result, now):
    """(退出码, 一句话)。"""
    regs = result["registrations"].values()
    comps = {k: v for k, v in result["components"].items() if isinstance(v, dict)}
    unreadable = [k for k, v in result["components"].items() if v is None]
    skipped = [k for k, v in result["components"].items() if v == SKIP]
    lost = sum(1 for r in regs if r["state"] == "lost") + len(result.get("unregistered", []))
    readable = sum(1 for r in regs if r["state"] == "ok")
    bad = sum(1 for r in regs if r["state"] == "bad")
    retired = sum(1 for r in regs if r["state"] == "retired")
    reg_missing = sum(len(r["missing"]) for r in regs)
    missing = sum(len(v["missing"]) for v in comps.values()) + reg_missing
    extra = sum(len(v["extra"]) for v in comps.values())
    live_total = sum(v["live"] for v in comps.values()) + sum(r["keys"] for r in regs)
    stamp = time.strftime("%m-%d %H:%M", time.localtime(now))
    if not comps and not readable:
        return 2, f"本机读不到任何快捷键配置，没法核对（{stamp}）"
    problems = []
    if lost:
        problems.append(f"{lost} 款装着的 App 登记断了或没登记、键整份不见")
    if bad:
        problems.append(f"{bad} 份登记读不出")
    if missing:
        problems.append(f"{missing} 个生效的键查不到")
    if extra:
        problems.append(f"{extra} 个已不生效的键还列着")
    tail = []
    if retired:
        tail.append(f"另有 {retired} 份已撤下 App 的过时登记")
    if unreadable:
        tail.append(f"{len(unreadable)} 类配置读不出")
    if skipped:
        tail.append(f"{len(skipped)} 类在运行、未核")
    base = f"{readable} 份能读的 App 登记和 {len(comps)} 类配置共 {live_total:,} 个生效的键"
    note = ("；" + "，".join(tail)) if tail else ""
    if problems:
        return 1, f"快捷键页和本机生效的对不上：{base}，" + "，".join(problems) + f"{note}（{stamp}）"
    return 0, f"快捷键页和本机生效的对得上：{base}，缺 0、多 0{note}（{stamp}）"


def report(result):
    """明细（只进本机日志，不推手机）。"""
    for name, reg in sorted(result["registrations"].items()):
        flag = {"ok": "", "lost": "  ← 链接断了，App 还装着", "retired": "  ← 链接断了，App 已撤下", "bad": "  ← 读不出"}[reg["state"]]
        temp = "  ← 链接指向临时目录，删了就断" if reg["temp"] else ""
        print(f"登记 {name}: {reg['keys']} 个键，页面缺 {len(reg['missing'])}{flag}{temp}")
        for row in reg["missing"][:SHOWN]:
            print("    缺", " / ".join(row))
    for name in result.get("unregistered", []):
        print(f"App {name}: 自带键清单，keys.d 里没有对上它的登记  ← 键整份不在页上")
    for comp, value in result["components"].items():
        if value is None or value == SKIP:
            print(f"{LABEL[comp]}: " + ("读不出" if value is None else "在运行，不核"))
            continue
        print(f"{LABEL[comp]}: 生效 {value['live']}，页面 {value['page']}，缺 {len(value['missing'])}，多 {len(value['extra'])}")
        for key in value["missing"][:SHOWN]:
            print("    缺", key)
        for key in value["extra"][:SHOWN]:
            print("    多", key)


def self_test():
    rows = [{"component": "yabai", "key": "ctrl + shift - y"}, {"component": "A", "key": "⌘R", "description": "刷新"},
            {"component": "karabiner", "key": "cmd+h", "description": "on", "mode": "global"},
            {"component": "karabiner", "key": "y", "description": "off", "mode": "disabled"},
            {"component": "hammerspoon", "key": "right-cmd+b", "description": "切换 Dia"},
            {"component": "keyboard-maestro", "key": "cmd+shift+tab", "description": "(unnamed macro)"}]
    kb_on = "on | " + karabiner_trigger({"key_code": "h", "modifiers": {"mandatory": ["left_command"], "optional": ["caps_lock"]}})
    km_live = km_trigger({"MacroTriggerType": "HotKey", "KeyCode": 48, "Modifiers": 768})
    def regs(*states):
        return [{"name": f"r{i}", "state": s, "rows": [("A", "⌘R", "刷新")] if s == "ok" else [], "temp": False}
                for i, s in enumerate(states)]
    now = time.time()
    cases = [
        ("all match", compare(rows, regs("ok"), {"yabai": ["ctrl + shift - y"], "karabiner": [kb_on]}), 0),
        ("karabiner rule kept its text but moved to another key",
         compare(rows, regs(), {"karabiner": ["on | " + karabiner_trigger({"key_code": "j", "modifiers": {"mandatory": ["command"]}})]}), 1),
        ("hammerspoon not running: its page rows are dead", compare(rows, regs(), {"hammerspoon": []}), 1),
        ("hammerspoon running: not checked", compare(rows, regs("ok"), {"hammerspoon": SKIP}), 0),
        ("keyboard maestro hot key matches", compare(rows, regs(), {"keyboard-maestro": [km_live]}), 0),
        ("keyboard maestro engine off", compare(rows, regs(), {"keyboard-maestro": []}), 1),
        ("installed app ships keys.json but never registered", compare(rows, regs("ok"), {}, ["Foo"]), 1),
        ("retired registration only", compare(rows, regs("ok", "retired"), {"yabai": ["ctrl + shift - y"]}), 0),
        ("installed app lost its registration", compare(rows, regs("ok", "lost"), {}), 1),
        ("live key not on page", compare(rows, regs(), {"yabai": ["ctrl + shift - y", "alt - x"]}), 1),
        ("page lists a key no longer live", compare(rows, regs(), {"yabai": []}), 1),
        ("registered row missing from page", compare(rows[:1], regs("ok"), {}), 1),
        ("disabled karabiner rule not counted", compare(rows, regs(), {"karabiner": [kb_on]}), 0),
        ("nothing readable", {"registrations": {}, "components": {"yabai": None}}, 2),
    ]
    failed = 0
    for name, result, want in cases:
        got = verdict(result, now)[0]
        failed += got != want
        print(("ok   " if got == want else "FAIL ") + f"{name}: exit {got} (want {want})")
    checks = [
        ("ghostty prefixes stripped", ghostty_combo("global:unconsumed:ctrl+a"), "ctrl+a"),
        ("karabiner page key and from agree",
         karabiner_trigger("fn+cmd+h"), karabiner_trigger({"key_code": "h", "modifiers": {"mandatory": ["fn", "command"]}})),
        ("karabiner raw JSON key", karabiner_trigger('{"key_code": "semicolon", "modifiers": {"optional": ["any"]}}'), ";"),
        ("keyboard maestro key code and page key agree", km_live, km_trigger("cmd+shift+tab")),
    ]
    for name, got, want in checks:
        failed += got != want
        print(("ok   " if got == want else "FAIL ") + f"{name}: {got}")
    total = len(cases) + len(checks)
    print(f"self-test: {total - failed} of {total} cases as expected")
    return 1 if failed else 0


def main(argv):
    if argv in (["-h"], ["--help"]):
        print(__doc__)
        return 0
    if argv == ["--self-test"]:
        return self_test()
    if argv:
        print(__doc__, file=sys.stderr)
        return 2
    now = time.time()
    rows = product_rows()
    if rows is None:
        print(f"MacKit 的快捷键查询没给出结果，没法核对（{time.strftime('%m-%d %H:%M', time.localtime(now))}）")
        return 2
    regs = registrations() if KEYS_D.is_dir() else []
    unregistered = unregistered_apps(regs)
    live = {}
    for comp, (reader, _) in LIVE.items():
        try:
            live[comp] = reader()
        except (OSError, ValueError, KeyError, TypeError, tomllib.TOMLDecodeError, subprocess.TimeoutExpired,
                plistlib.InvalidFileException):
            live[comp] = None
    result = compare(rows, regs, live, unregistered)
    report(result)
    code, sentence = verdict(result, now)
    print(sentence)
    return code


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
