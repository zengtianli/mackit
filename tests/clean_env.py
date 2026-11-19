#!/usr/bin/env python3
"""干净环境走一遍（交得出去，本人 2026-11-18）：拿当前源码的候选包 MacKit.app，按“别人的 Mac”从装到用。

共享原版 ~/Dev/tools/dev/lib/tools/macapp/clean_env.py 原生模式的一份小配置：包先拷进临时目录、只跑拷贝；空家目录（HOME 与
CFFIXED_USER_HOME 都指过去：没有本人的 ~/.config、~/.local/share/mackit、安装记录）、PATH 只有系统目录、不带本人的环境变量；
每步套沙箱：读写本人家目录、经 cfprefsd 读本人偏好、钥匙串、登录项、TCC 框、窗口服务器、launchctl/open 全都挡下（拦到读写
本人家目录即判失败）。跑的都是包里冻结的 Python 引擎 Contents/Resources/core/bin/mackit（App 每页调的同一个；不用装 Python），
不带 --home＝她自己的家目录（App 也是 --home <自己的家目录>）。不装软件（不跑 deps --install、Homebrew），不改系统设置
（不碰 Karabiner、yabai、skhd、应用语言），装的只是 developer 预设的配置链接，全在她的空家目录里，最后恢复掉。依次：
  1. 第一次打开：包内引擎与 VERSION 一致；App 首屏那一调（gui snapshot）说没装过、预设 developer、14 个组件、快捷键表有内容、
     配置源将放在她的 ~/.local/share/mackit；status 同样说没装过、没有命令链接；不准备配置源也能预览（plan 读包里那份，
     source_ready=false）；这几条读命令一个文件都不写。「设置…」那组（mackit config status）：iCloud 记住配置默认关、没设过。
  2. 检查更新（mackit update check，App 主程序答，不起窗口）：读 GitHub zengtianli/mackit 的 Releases；读到要说当前与最新版本
     （标签 v0.3.7 不带 build：同版本要说“已是最新”，不写 (0)），读不到给“检查未完成：原因”（原因是中文人话）。另在断网的一步（共享 offline: true）再跑一次，读不到那条路每次都走到、几秒内返回。
  3. 预览：mackit prepare 从包里那份建配置源（她的 ~/.local/share/mackit），App 的「预览配置变化」（gui preview）给出计划、
     确认令牌与各软件是否已装；plan 的每个目标都在她家目录里；select、keys、deps --json、file list、doctor 照常答。
  4. 安装与使用：按预览令牌 apply（developer 预设，不含 Karabiner/Hammerspoon/yabai，不碰正在跑的服务）→ status 说已装、
     ~/.local/bin/mackit 指向包内命令 → 各链接指向她的配置源与 ~/.local/state/mackit → doctor 不再报“没装” →
     读配置文件、写一份她自己的 local.zsh（file write 带摘要校验）再读回。
  5. 恢复：mackit restore 撤掉这次安装，链接都不在了，她写的 local.zsh 留着（恢复只撤安装，不删她的覆盖）。
  6. 离屏自检（offscreen：只这一步放开窗口服务器，activation policy prohibited，不出窗口、不抢焦点）：主程序 --ui-self-test
     在一次性演示目录里跑真实界面与引擎，六页离屏截图、预设、搜索、预览、文件草稿、窗口设置、应用语言批改与恢复；
     演示目录里的假 Office 包（真实微软包名）一个都没登记进这台 Mac 的 LaunchServices（ui.demo_apps_not_registered）。
结果写 build/clean-env/report.json（build 是 build.noindex 的链接）；有一步不对退出码 1。

    cd ~/Apps/mackit && python3 tests/clean_env.py [--app build/local/app/MacKit.app] [--keep]
    （等价：python3 ~/Dev/tools/dev/lib/tools/macapp/clean_env.py tests/clean_env.py）
候选包：sop.candidate（bash scripts/build-app.sh --local → build/local/app/MacKit.app）；本机直装 install-local.sh 也重出同一份并写
perf/build-receipt.json。记录的 notes.candidate 写下被测包的版本、build、主程序摘要，以及它与哪份回执对得上。
"""
from __future__ import annotations

import hashlib
import json
import os
import plistlib
import sys
from pathlib import Path

REPO = Path(__file__).resolve().parents[1]
SHARED = Path.home() / "Dev/tools/dev/lib/tools/macapp"
M = "{res}/core/bin/mackit"  # 包里冻结的引擎（PyInstaller onedir），App 的 EngineClient 调的就是它
SOURCE = "{home}/.local/share/mackit"  # 她这台第一次用时的配置源
VERSION = (REPO / "VERSION").read_text(encoding="utf-8").strip()


def gui(name: str, request: dict, **spec) -> dict:
    """App 的同一调：EngineClient 起 core/bin/mackit --home <NSHomeDirectory> gui，请求从 stdin 进，一个 JSON 从 stdout 出。"""
    return {"name": name, "run": [M, "--home", "{home}", "gui"], "stdin": json.dumps(request), **spec}


CONFIG = {
    "name": "mackit",
    "app": "build/local/app/MacKit.app",
    "vars": {"version": VERSION},
    "commands": [
        # —— 1. 第一次打开，什么都没装 ——
        {"name": "first_run.engine_version", "run": [M, "--version"], "json": False,
         "expect": {"stdout": {"$contains": VERSION}}},
        gui("first_run.app_snapshot", {"action": "snapshot"}, save="snapshot",
            expect={"ok": True, "installed": False, "profile": "developer", "sourceRoot": SOURCE, "appVersion": "{version}",
                    "sourceVersion": "{version}", "components": {"$len_ge": 14}, "keys": {"$len_ge": 1},
                    "transactions": {"$eq": []}, "profiles.developer": {"$len_ge": 1}}),
        {"name": "first_run.status", "run": [M, "status", "--json"],
         "expect": {"ok": True, "installed": {"$eq": {}}, "root": SOURCE, "transactions": {"$eq": []},
                    "app.installed": False, "app.appVersion": "{version}", "commandLink.exists": False}},
        {"name": "first_run.plan_reads_bundled_copy", "run": [M, "plan", "--json"], "save": "plan_before",
         "expect": {"ok": True, "profile": "developer", "root": SOURCE, "source_ready": False, "entries": {"$len_ge": 8},
                    "token": {"$truthy": True}}},
        {"name": "first_run.config_status", "run": [M, "config", "status", "--json"], "timeout": 60,
         "expect": {"ok": True, "sync_enabled": False, "app_running": False, "keys": {"$eq": []}}},
        # —— 2. 检查更新：exit 不管（读到 0，读不到 1），steps 里按结果判 ——
        {"name": "update.check_ran", "run": [M, "update", "check", "--json"], "exit": [0, 1], "timeout": 75,
         "save": "update_online", "expect": {"command": "update check", "source.kind": "github",
                                             "source.repository": "zengtianli/mackit", "current.version": "{version}"}},
        {"name": "update.offline_ran", "run": [M, "update", "check", "--json"], "offline": True, "exit": 1, "timeout": 45,
         "save": "update_offline", "expect": {"ok": False, "error.code": "check_incomplete", "current.version": "{version}"}},
    ],
}


def under(path, root) -> bool:
    p = Path(str(path))
    return p == Path(str(root)) or Path(str(root)) in p.parents


def check_update(ce, name: str, got: dict):
    got = got or {}
    if got.get("ok"):
        latest = got.get("latest") or {}
        ok = bool(latest.get("version")) and bool(got.get("state") or got.get("message"))
        # GitHub 标签 v0.3.7 不带 build（读回 "0"）：同版本要说“已是最新”，不能说“本机比渠道新”、也不写 (0)
        if latest.get("version") == (got.get("current") or {}).get("version"):
            ok = ok and got.get("state") == "up_to_date" and "(0)" not in str(got.get("message"))
        ce.check(f"{name}.read_release", ok, json.dumps({k: got.get(k) for k in ("state", "message", "current", "latest")},
                                                       ensure_ascii=False, default=str)[:600])
    else:
        error = got.get("error") or {}
        message = str(error.get("message") if isinstance(error, dict) else error)
        reason = message.split("：", 1)[-1].strip()
        # 原因是人话（中文），系统原话只放 detail
        plain = any("\u4e00" <= ch <= "\u9fff" for ch in reason)
        ok = isinstance(error, dict) and error.get("code") == "check_incomplete" and len(reason) >= 4 and plain and "Traceback" not in message
        ce.check(f"{name}.unreachable_says_why", ok, json.dumps(error, ensure_ascii=False)[:600])
    ce.notes.setdefault("update", {})[name] = {k: got.get(k) for k in ("ok", "state", "message", "error", "latest", "detail")}


def steps(ce):
    home = Path(str(ce.vars["home"]))
    source = home / ".local/share/mackit"

    # 1 收尾：读命令一个文件都不写（她只是打开看了看）
    written = sorted(str(p.relative_to(home)) for p in home.rglob("*") if p.is_file() or p.is_symlink())
    ce.check("first_run.reads_write_nothing", not written, "、".join(written[:8]))
    targets = [e.get("target", "") for e in (ce.vars.get("plan_before") or {}).get("entries", [])]
    ce.check("first_run.plan_targets_in_her_home", bool(targets) and all(under(t, home) for t in targets), "、".join(targets[:4]))

    # 2 收尾
    check_update(ce, "update.online", ce.vars.get("update_online"))
    check_update(ce, "update.offline", ce.vars.get("update_offline"))

    # —— 3. 预览 ——
    ce.run({"name": "preview.prepare_source", "run": [M, "prepare", "--json"],
            "expect": {"ok": True, "root": str(source), "created": True, "version": VERSION}})
    ce.run(gui("preview.app_preview", {"action": "preview"},
               expect={"ok": True, "plan.root": str(source), "plan.profile": "developer", "plan.entries": {"$len_ge": 8},
                       "token": {"$truthy": True}, "dependencies": {"$len_ge": 1}}))
    ce.run({"name": "preview.select_developer", "run": [M, "select", "--profile", "developer", "--json"],
            "expect": {"ok": True}})
    ce.run({"name": "preview.keys", "run": [M, "keys", "--json"], "expect": {"ok": True, "count": {"$ge": 1}}})
    ce.run({"name": "preview.keys_conflict_check", "run": [M, "keys", "--conflicts-with", "ctrl+alt+h", "--json"],
            "expect": {"ok": True, "profile": "developer"}})
    # 只读各软件是否已装（Homebrew 不在也照答），不装
    ce.run({"name": "preview.deps_read_only", "run": [M, "deps", "--json"],
            "expect": {"ok": True, "dependencies": {"$len_ge": 1}}})
    files = ce.run({"name": "preview.file_list", "run": [M, "file", "list", "--json"],
                    "expect": {"ok": True, "files": {"$len_ge": 1}}})
    paths = [f.get("path", "") for f in (files or {}).get("files", [])]
    ce.check("preview.files_in_her_home", bool(paths) and all(under(p, home) for p in paths), "、".join(paths[:4]))
    ce.run({"name": "preview.doctor_before_install", "run": [M, "doctor", "--json"], "exit": 1,
            "expect": {"issues": {"$contains": "not installed: zsh"}}})

    # —— 4. 安装（按预览令牌）与使用 ——
    plan = ce.run({"name": "install.plan", "run": [M, "plan", "--json"],
                   "expect": {"ok": True, "root": str(source), "source_ready": True, "token": {"$truthy": True}}})
    token = (plan or {}).get("token") or "missing"
    applied = ce.run({"name": "install.apply_with_token", "run": [M, "apply", "--token", token, "--json"], "timeout": 120,
                      "expect": {"ok": True, "changed": {"$gt": 0}, "transaction": {"$truthy": True}, "profile": "developer"}})
    tx = (applied or {}).get("transaction") or ""
    ce.run({"name": "installed.status", "run": [M, "status", "--json"],
            "expect": {"ok": True, "installed.profile": "developer", "app.installed": True, "transactions": {"$len_ge": 1},
                       "commandLink.symlink": True, "commandLink.current": True}})
    links = {".config/nvim": source / "components/nvim", ".config/tmux": source / "components/tmux",
             ".config/starship.toml": source / "components/starship/starship.toml"}
    wrong = [f"{rel} → {os.readlink(home / rel) if (home / rel).is_symlink() else '不是链接'}"
             for rel, want in links.items() if not ((home / rel).is_symlink() and (home / rel).resolve() == want.resolve())]
    zshrc = home / ".zshrc"
    if not (zshrc.is_symlink() and under(zshrc.resolve(), home / ".local/state/mackit/generations")):
        wrong.append(".zshrc 不指向她的 ~/.local/state/mackit/generations")
    cmd = home / ".local/bin/mackit"
    if not (cmd.is_symlink() and cmd.resolve() == (ce.app / "Contents/Resources/core/bin/mackit").resolve()):
        wrong.append("~/.local/bin/mackit 不指向包内命令")
    ce.check("installed.links_point_to_her_source", not wrong, "；".join(wrong))
    ce.run({"name": "installed.doctor_no_missing_config", "run": [M, "doctor", "--json"], "exit": [0, 1], "save": "doctor_after"})
    issues = (ce.vars.get("doctor_after") or {}).get("issues") or []
    stale = [i for i in issues if i.startswith(("not installed:", "different source"))]
    ce.check("installed.doctor_config_in_place", not stale, "、".join(stale[:5]))
    ce.notes["doctor_after_install"] = issues[:12]  # 只剩缺软件（PATH 只有系统目录）与按键提示，看得见
    ce.run({"name": "use.read_config", "run": [M, "file", "read", "nvim", "--json"],
            "expect": {"ok": True, "path": {"$contains": str(source)}, "content": {"$truthy": True}}})
    body = "# 她自己的 zsh 覆盖（clean_env）\nalias ll='ls -la'\n"
    ce.run({"name": "use.write_local_override", "run": [M, "file", "write", "local", "--digest", "absent", "--from", "-", "--json"],
            "stdin": body, "expect": {"ok": True}})
    local = home / ".config/mackit/local.zsh"
    ce.check("use.override_saved_in_her_config", local.is_file() and local.read_text(encoding="utf-8") == body, str(local))
    ce.run({"name": "use.read_back_override", "run": [M, "file", "read", "local", "--json"],
            "expect": {"ok": True, "content": body}})

    # —— 5. 恢复 ——
    ce.run({"name": "restore.undo_install", "run": [M, "restore", tx, "--json"],
            "expect": {"ok": True, "restored": tx or "missing", "changed": {"$gt": 0}}})
    left = [rel for rel in [*links, ".zshrc", ".local/bin/mackit"] if (home / rel).exists() or (home / rel).is_symlink()]
    ce.check("restore.links_gone", not left, "、".join(left))
    ce.check("restore.her_override_kept", local.is_file(), str(local))
    ce.run({"name": "restore.status", "run": [M, "status", "--json"],
            "expect": {"ok": True, "installed": {"$eq": {}}, "app.installed": False}})

    # —— 6. 界面离屏自检（真实视图与引擎，一次性演示目录） ——
    demo = Path(str(ce.vars["work"])) / "mackit-accept-clean-env"
    demo.mkdir()
    shots = Path(str(ce.vars["work"])) / "ui-shots"
    ui = ce.run({"name": "ui.self_test_offscreen", "run": ["{exe}", "--ui-self-test", "--demo-home", str(demo)],
                 "env": {"SOP_OUT_DIR": str(shots)}, "offscreen": True, "timeout": 180,
                 "expect": {"ok": True, "screenshots": {"$len_ge": 6}, "checks.never_visible_or_key": True}})
    # 演示目录里的假 Word/Excel/PowerPoint 用真实微软包名：App 不能把它们登记进这台 Mac 的 LaunchServices
    # （退出时共享原版会把临时目录里的登记全注销再核 launchservices.clean；这里核的是 App 自己根本没登记）
    import clean_env as shared
    try:
        registered = shared.ls_registered_under([demo])
        ce.check("ui.demo_apps_not_registered", not registered, "、".join(registered[:3]))
    except Exception as e:  # 读不了登记表也判失败，不当“没登记”
        ce.check("ui.demo_apps_not_registered", False, f"读不了 LaunchServices 登记，判不了：{e}")
    failed = sorted(k for k, v in ((ui or {}).get("checks") or {}).items() if not v)
    ce.notes["ui_self_test"] = {"checks": len((ui or {}).get("checks") or {}), "failed": failed, "language": (ui or {}).get("language"),
                                "error": (ui or {}).get("error") or None}

    # 被测包：版本、build、主程序摘要，与哪份回执对得上
    info = plistlib.loads((ce.app / "Contents/Info.plist").read_bytes())
    exe = hashlib.sha256((ce.app / "Contents/MacOS/MacKit").read_bytes()).hexdigest()
    matched = []
    for rel in ("build/accept/candidate-receipt.json", "perf/build-receipt.json"):
        try:
            meta = json.loads((REPO / rel).read_text(encoding="utf-8"))
        except (OSError, ValueError):
            continue
        if meta.get("artifact", {}).get("sha256") == exe:
            matched.append({"receipt": rel, "commit": meta.get("source", {}).get("commit"), "dirty": meta.get("source", {}).get("dirty"),
                            "source_sha256": meta.get("source", {}).get("sha256"), "built_at": meta.get("built_at")})
    ce.notes["candidate"] = {"app": str(ce.source), "version": info.get("CFBundleShortVersionString"),
                             "build": info.get("CFBundleVersion"), "executable_sha256": exe, "receipts": matched}


if __name__ == "__main__":
    sys.path.insert(0, str(SHARED))
    import clean_env
    sys.exit(clean_env.main([__file__, *sys.argv[1:]]))
