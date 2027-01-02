# MacKit · 配置助手

<p align="center"><img src="docs/media/demo-en.gif" width="800" alt="MacKit demo: find, edit and restore terminal, editor and desktop shortcut settings in one place"></p>

In the local development build, drag settings JSON, a folder, ZIP (including Finder wrappers and Windows GBK filenames), RAR, 7z, or loose files into the main window, or click **Import Files**. Review the detected type, included files and skipped items before confirming. MacKit settings use the existing settings backup and restore workflow. Loose files go into a folder you can name under `~/.local/state/mackit/imports/`; previous folders with the same name move to the adjacent `import-backups/`. Imported scripts are stored as files. An import accepts up to 1,024 entries and 32 MiB of expanded data.

```sh
mackit import preview MySettings.zip --json
mackit import apply MySettings.zip --token "paste the digest from the preview" --json
```

Automatic checks, downloads and idle installation are optional and default to off for new settings; upgrades retain existing choices. Use the shared configuration/update window or `mackit update options --json` and `mackit update options --interval 6 --auto-check on --yes`. Busy work or unsaved edits defer installation. The public GitHub source does not offer private channel switching. Imports validate preset names, component lists and update option types/ranges before applying anything. Isolated update tests require a disposable bundle identity and its own preference domain in addition to private support directories.

“Configuration and Updates…” offers optional iCloud sync and configuration export/import for your preset and component selection. Portable choices live in `~/.config/mackit/portable-preferences.json`; installation receipts, source paths, permissions, private overrides and service state stay local. On a new Mac, restored choices can be previewed before the existing install workflow. “Check for Updates…” checks the official MacKit release on demand.

[中文](README.md) · [Website](https://mackit.tianli.cyou/en/) · [Shortcut handbook](https://mackit.tianli.cyou/keys.html)

A Mac configuration kit with one place to find your keys, edit native configuration, and restore what you had before.

MacKit brings zsh, Neovim, Hammerspoon, Ghostty, tmux, Yazi, Karabiner and yabai/skhd into one maintained source. A native SwiftUI app and the standard-library CLI share the same installation engine. The app bundles its runtime and does not stay resident when closed. Existing applications keep their own runtimes.

Version 0.3.5 renames the app to **MacKit** (display name MacKit · 配置助手) and gives every app page a matching command (`status`, `prepare`, `plan`/`apply`, `deps`, `keys`, `file`, `window`, `restore`, `link`) for agents and scripts (see [Command line for agents and scripts](#command-line-for-agents-and-scripts)). Configuration content, shortcuts and install semantics are unchanged; upgrading from an older version is described below.

## Download the macOS app

The development build adds **Application Settings** (⌘6): search installed apps, choose a bundled display language, or switch Word, Excel and PowerPoint to Simplified Chinese together. Reopen each app to apply its language. Follow-system and restore-last-change are supported; batches preflight every app, roll back failed writes and refuse to overwrite later external changes. This feature is not yet in the public package linked below.

```sh
mackit apps list Office --json
mackit apps language set com.microsoft.Word zh-Hans --json
mackit apps language set com.microsoft.Word system --json
mackit apps language office --json
mackit apps language restore --json
```

The GUI and CLI share one engine and change only the selected apps' language preferences. An open Application Settings page follows command saves and restores through filesystem events, without polling. Recovery records are under `~/.local/state/mackit/application-languages/`. An isolated `--home` discovers only its own `Applications/` and keeps all test preferences inside that directory.

Bundled copy and language names live in `data/application-settings.json`; optional `copy` and `languages` overrides in `~/.config/mackit/application-settings.json` are read at runtime, with malformed data falling back to bundled values.

[MacKit 0.3.7 packages and checksums](https://github.com/zengtianli/mackit/releases/tag/v0.3.7) · [Website and demo](https://mackit.tianli.cyou/)

Requires macOS 14+ and Apple Silicon. The app includes its runtime: Python and Git are not prerequisites to launch it. Developer ID signed and notarized by Apple.

The public release is 0.3.7 (2026101602). Its DMG is 12,461,434 bytes. The table identifies the build, device and date used for the runtime measurements.

<!-- lightweight:start -->
## Resource use

| Download | Idle memory | Idle CPU | Speed |
|---|---|---|---|
| **12.5 MB** (installed 27.7 MB) | **50.3 MB** | **0%** | **453 ms** |

Native SwiftUI; the configuration engine runs only for an action and exits, with no polling or scheduled tasks. Bundles a Python standard-library runtime with stripped symbols and no development-only files.

<sub>v0.3.7 (2026122513) · Mac18,5 / Apple M6 / macOS 27.4 · The installed app reads the local configuration and renders its initial view offscreen. Download size comes from the published DMG for this version. Runtime measurements identify the installed build. · measured 2026-12-25. Measured on the listed version and device; the current version and measurement scope are described on this page. Memory uses phys_footprint; CPU is CPU time ÷ wall time over a 60-second sampling window; sizes in decimal MB. Raw data: [perf/lightweight.json](perf/lightweight.json).</sub>
<!-- lightweight:end -->

1. Open the DMG and drag **MacKit** to **Applications**.
2. Select a preset and components in **安装配置**, then click **预览配置变化** to review changes.
3. Use **安装缺失软件与依赖** to install missing tools. If Homebrew is missing, use **安装 Homebrew** and complete its system installer.
4. Choose **备份并安装配置**, then reopen your terminal and the selected applications.

The Chinese-language app includes shortcut search, configuration editing with backups, dependency checks, and restoration. The Windows page (⌘5) turns yabai settings into an explained form, records skhd shortcuts by pressing them and flags clashes with other tools, adds app rules visually, and regenerates yabairc / skhdrc with backups, optionally applying them to running yabai/skhd. Existing MacKit sources are reused; fresh installations use `~/.local/share/mackit`. Enter administrator passwords only in the system installer. Accessibility/Input Monitoring permissions remain user-controlled. Install yabai/skhd from their official instructions; once installed, the Windows page can start or stop them.

From 0.3.3 the `mackit` command ships inside the app: after installing from the app, `~/.local/bin/mackit` points into the app bundle and updates with it, while still working on the configuration source recorded at install (`edit`, `keys`, `doctor`, `update` are unchanged). Existing installs switch by installing again from the app, or by running `"/Applications/MacKit.app/Contents/Resources/core/bin/mackit" link`; `mackit restore <transaction>` brings back the previous link. Source checkouts installed with `./install.sh` keep their existing link.

The app is now named **MacKit** (display name MacKit · 配置助手, bundle ID `cyou.tianli.mackit` unchanged); 0.3.4 and earlier installed as Tianli MacKit. When upgrading, drag the new app to Applications, run `"/Applications/MacKit.app/Contents/Resources/core/bin/mackit" link` once, then move the old Tianli MacKit to the Trash; `mackit doctor` points out a link that still targets the old app.

Keyboard navigation: ⌘1–5 switch pages, ⌘F search, ⌘R refresh, ⌘S save, ⌘Return preview. The app package is arm64; Intel users can use the CLI below.

[App guide](docs/macos-app.md) · [Build the app](docs/build-app.md)

## CLI installation from source

Requires macOS, Python 3.11+, Git and the applications you choose. Neovim configuration requires 0.11+. Use Homebrew to install missing tools; `mackit deps` prints the selected dependency commands.

```sh
git clone https://github.com/zengtianli/mackit.git ~/.local/share/mackit
cd ~/.local/share/mackit
./bin/mackit deps
./install.sh                         # inspect changes
./install.sh --apply                 # back up and install
```

Start a new terminal, then:

```sh
config nvim                         # editor entry
mackit edit nvim-keys                # all custom editor keys
mackit keys 编号                     # find the 01_, 02_ numbering action
mackit doctor                       # sources, dependencies, key conflicts (incl. keys.d apps, Keyboard Maestro)
mackit restore                      # restore the most recent installation
```

Apps can register their shortcuts in `~/.config/mackit/keys.d/<app>.json` (`[{"component","mode":"global|app:<Name>","key","description"}]`). `mackit keys` lists them, and `mackit doctor` reports two tools claiming one global key, or an in-app key that a global key intercepts first. Active Keyboard Maestro hot-key macros are read in read-only. Hammerspoon keys are listed only while Hammerspoon is running: once it quits it binds nothing, so the catalog drops them.

Choose components: `./install.sh --apply --components zsh,nvim,tmux`. Existing files and symlinks are moved into a transaction backup, not discarded. If you replace an installed link with new content, restore refuses to erase that content. Local additions in `~/.config/mackit/` survive updates and restores.

## Command line for agents and scripts

Everything you can see or do in the app has a command (the GUI is for people, the CLI for agents). Both call one engine: `mackit/cli.py` owns planning, installing and restoring, and `mackit/gui.py` with `mackit/window.py` is the business layer behind each app page. Commands reuse the same validation, digest locks, backups and transaction records rather than a second implementation. Read commands take `--json` for a stable object with `"ok"` and never write state; failures exit non-zero, and with `--json` print `{"ok": false, "error": …}`.

```sh
mackit status --json                          # preset, source, app/source versions and build number (app.appBuild), transactions, mackit link state
mackit prepare --json                         # what the app's Preview does: prepare the configuration source (no-op when ready); needed before file and window writes
mackit plan --json                            # preview with a token
mackit select --components zsh,nvim --json     # remember the Set up page's preset and component choice (installs nothing); read back as status app.selected
mackit apply --token <token>                  # install only if the targets are unchanged since the preview; one restorable transaction (a stale token creates nothing)
                                              # with karabiner selected the result has "karabiner": a running Karabiner is told to re-read only when the file is newer than its last load, confirmed from its log
mackit doctor --json                          # sources, dependencies, command link, key conflicts; exit 1 on issues
mackit deps --json                            # installed state per formula/cask; --check exits 1 when something is missing
mackit deps --install                         # brew install only what is missing (real HOME only; progress on stderr, poll deps --json)
mackit keys 编号 --json                       # shortcut catalog as {ok, count, rows} (with keys.d and Keyboard Maestro)
mackit keys --conflicts-with ctrl+alt+h --json   # global-key clash hint, the same rule as the Windows page and doctor
mackit file list --json                       # every Files-page entry, including local / local-keys / hs-local
mackit file read nvim-keys --json             # content + sha256 digest
mackit file write nvim-keys --digest <digest> --from new.lua   # refused on a stale digest; the old file goes to editor-backups
mackit window status --json                   # yabai/skhd state, live values, saved settings/rules/hotkeys, actions, digest
mackit window set window_gap=8 layout=bsp     # validated, yabairc regenerated after a backup; --apply also updates running yabai/skhd
mackit window hotkey add --key ctrl+alt+h --action focus-west   # or --command '<one line>'; --replace for a bound key
mackit window hotkey remove --key ctrl+alt+h
mackit window rule add --app "System Settings" --manage off
mackit window save --digest <digest> --from window.json         # replace everything, same shape as window status --json's window
mackit window service stop skhd               # start/stop yabai or skhd (real HOME only)
mackit karabiner status --json                # is Karabiner running, the rule source and its digest, rule counts, the active generation, the last re-read, whether the active file was loaded since it last changed (loaded.current)
mackit karabiner rule list --json             # every rule: number, on/off, description, starting keys; rule show --index 4 prints one
mackit karabiner rule add --from rule.json --apply   # add a key-to-key rule (one with shell_command is refused); --apply regenerates and has Karabiner re-read
mackit karabiner rule disable --index 4       # enable / disable / remove by --index or --description; the previous file goes to editor-backups
mackit karabiner reload --json                # does nothing when the log already shows the active file loaded (already_current, exit 0); otherwise asks for a re-read and confirms it, exit 1 when unconfirmed (real HOME only)
mackit restore <transaction> --json           # undo the newest transaction
mackit link                                   # point ~/.local/bin/mackit at this app's command (recorded, restorable)
mackit config status --json                   # the Settings… window: the iCloud switch, the sync status sentence under it, the portable settings (preset and components), whether the app is running (read-only)
mackit config export -o selection.json        # export: the same file as the window's 导出配置… (--force overwrites; -o - prints to stdout)
mackit config import selection.json --yes     # import: backs up the current settings, then replaces them; remembers the selection, installs nothing
mackit config sync on --yes                   # the 使用 iCloud 记住配置 switch (off turns it off; --dry-run only says whether it would change); read back with config status
mackit update check --json                    # check for updates: current version and build, the latest release, whether it is newer, how to upgrade (records local check history; reads the release record online)
mackit update install --dry-run --json        # what upgrading would do (read-only); replace --dry-run with --yes to do it: verifies the release and its signature, replaces MacKit.app; read back with update check
mackit lid status --json                      # does closing the lid sleep (pmset SleepDisabled), power source and battery, the menu bar icon (read-only)
mackit lid on                                 # keep running with the lid closed (sudo -n pmset -a disablesleep 1; off restores the macOS default, toggle switches; real HOME only)
mackit lid menubar on                         # the MacKit Lid menu bar icon: shown now and at every login (LaunchAgent); off removes it, status reads it back
```

Switching needs a passwordless sudo rule for exactly these two commands (`sudo visudo -f /etc/sudoers.d/mackit-lid`): `%admin ALL=(root) NOPASSWD: /usr/bin/pmset -a disablesleep 0, /usr/bin/pmset -a disablesleep 1`. Without it, the command and the icon show that line. The icon is a small helper inside the app (`MacKit.app/Contents/Helpers/MacKit Lid.app`): a cup means the Mac keeps running with the lid closed, a moon means it sleeps; click to switch, through `mackit lid on|off`. `mackit lid` posts a notification after each switch (`notifyutil -p cyou.tianli.mackit.lid`) and the icon follows at once; a hotkey script of your own can post the same one. Changes from other tools show up when the system writes pmset's settings file back, which can take a few seconds. No polling. Macs without a battery (mini, iMac, Studio) have no lid and show nothing.

`--home <dir>` (any folder other than your own home) is a sandbox: no software installs, no service start/stop, nothing applied to running yabai/skhd, and no file written outside the folder. Whether you run the app's command or a source checkout's `bin/mackit`, the configuration source is prepared as the app prepares it, in `<dir>/.local/share/mackit`: `plan` reports it without creating it, and `prepare` or `apply` creates it from the built-in copy, so window and file writes land inside the sandbox. If a sandbox recorded a source outside itself (source commands before 0.3.5 did), that source is read-only there and writes are refused; start from a new folder.

Without `--home`, commands act on this Mac's real configuration, whose source is the folder recorded at install time. For an install from a git checkout (`./install.sh`) that is the checkout itself, so `mackit window …` and `mackit file write` change files in the checkout, just as saving in the app does.

Exit codes: 0 success (an empty result is still success); 1 the operation failed or was refused (stale digest, failed validation, an unconfirmed `karabiner reload`, issues from doctor or deps --check); 2 usage error, which with `--json` also prints `{"ok": false, "error": "usage: …"}`. `apply` and `--apply` exit 0 whenever the install itself worked; what happened to Karabiner is the `karabiner` object of the result: `reloaded` true means its log holds a load newer than this change; `reason` `already_current` means the log already shows a load after the active file last changed, so no new line is expected; `not_confirmed` with `expected` true means the file is newer than the last load, a re-read was requested and no line came, and with `expected` null that the log holds no earlier load to compare with. The `karabiner` and `select` commands fail with `{"ok": false, "error": {"code": "…", "message": "…"}}`; the other commands keep a one-sentence `error`. The end of `mackit --help` lists the read commands, the write commands, the output shape and what exists only in the window.

`config …`, `update check` and `update install` are the items of the app's Settings… window. They belong to the app itself (its preference domain, version, release channel and the installed bundle), so the app's executable answers them and `mackit` only forwards the words; use the app's own command (`~/.local/bin/mackit`), since `bin/mackit` in a source checkout answers `app_missing`. The commands and the window read and write one set of settings: when a command flips the switch or imports a selection, an open window follows on its own. They open no window and take no focus. `sync_status` in `config status` is the sentence under the switch: while the app is running it is the sentence the app shows right now (`from` is `app`, `live` is true); otherwise it is what the last sync pass left behind, with its time (`record`), or, with no usable record, the value a window opens with (`derived`). `update install --yes` is the window's 升级到新版…: it verifies the release and its signature, asks a running MacKit to quit, replaces `MacKit.app` and reopens it, keeps the configuration, rolls back when the replacement fails and moves the replaced app to the Trash. With nothing newer it exits 0 (`installed` false); `--dry-run` shows what it would do, and `update check` reads the result back. It can take minutes (the download and its verification each have a limit). When it does not finish it exits 1 and `error.code` says where it stopped: `check_incomplete`, `manual_install` (this install location or channel cannot be replaced by a command; the download address is given), `upgrade_failed`, `app_busy`, `replace_failed`, `cleanup_failed` (the new version is in place, the old bundle could not be moved away). Failures print `{"ok": false, "command": "…", "error": {"code": "…", "message": "…"}}`; besides a wrong argument (`usage`), exit code 2 also covers `import`, `sync` or `update install` without `--yes` (`confirmation_required`) and an export onto an existing file without `--force` (`file_exists`). `mackit config --help` has every output field and error code. These settings live outside any `--home` folder (the switch in the app's preference domain, backups in Application Support, the copy in iCloud Drive), so under a sandbox `--home` `config` answers `isolated_home`; `update install` replaces the app installed on this Mac, so under a sandbox `--home` it answers `isolated_home` too and touches nothing, `update check` is read-only and records nothing, but it reads the update options and channel in this Mac's preference domain, so it also refuses a sandbox home. The original `mackit update` (no subcommand: `git pull --ff-only` on a source checkout) is unchanged.

Since 0.3.5 `keys --json` prints `{ok, count, rows}`; earlier versions printed a bare array of rows.

GUI-only: recording a key by pressing it (the CLI takes the key name), Reveal in Finder, opening the permission panes in System Settings, downloading the official Homebrew package and opening the system installer (`deps --json` gives the package URL when brew is missing), page switching and search focus, unsaved-draft and quit prompts, and the online handbook/GitHub links. The app reaches the same engine through `mackit gui`, an unlisted JSON channel.

## Profiles

- **developer**: native Neovim movement and Ctrl-W window commands; optional desktop integrations are not installed by default.
- **tianli**: S/Q save/quit, J/K move 15 lines, Space leader, Option-S tmux prefix and right-side modifier conventions. Select with `--profile tianli`. Business commands, credentials, history, Git identity and device identifiers are excluded from the release.

In the source after 0.3.6 the keys are split in two layers (installed with the tianli profile): Karabiner only maps keys to keys, and every key that runs a script or opens an app is an skhd binding that reports with a macOS notification. Nothing goes through Hammerspoon, so the keys work with Hammerspoon closed. Personal scripts are reached only through executables of the same name in `~/.config/mackit/bin/`; when a file is missing its key does nothing. Installing configuration does not grant Accessibility/Input Monitoring permission or start background services.

## Where to edit

| Task | Command | Source |
|---|---|---|
| Neovim keys | `mackit edit nvim-keys` | `components/nvim/lua/config/keymaps.lua` |
| Line numbers | `mackit edit number` | `components/nvim/lua/config/options.lua` |
| zsh keys | `mackit edit zsh-keys` | `components/zsh/keymaps.zsh` |
| Desktop keys | `mackit edit hs-keys` | `components/hammerspoon/keymaps.lua` |
| tmux keys | `mackit edit tmux-keys` | `components/tmux/keymaps.conf` |
| Personal shell | `mackit edit local` | `~/.config/mackit/local.zsh` |

Key declarations and action implementations are separate. Plugin activation can still be lazy; the declaration stays in the keymaps owner. The handbook is generated from these native sources using `python3 scripts/build-handbook.py`.

## Local additions and updates

See [configuration and recovery](docs/configuration.md). Local hooks are opt-in and run only when explicitly invoked. Optional document tools and office automation are not bundled.

For a Git checkout, `mackit update` accepts only a clean working tree and a fast-forward update. Keep your edits in Git or local overlays; review `mackit plan` and apply after an update. Archive users can install a new release beside the previous release and apply from it.

## Verification

```sh
python3 -m unittest discover -s tests -v
python3 scripts/build-handbook.py
bash scripts/build-app.sh --local     # development app build; installs and publishes nothing
```

Tests cover installation into isolated homes, idempotence, rollback, preservation of new user files and real headless Neovim numbering. Source checks do not prove which external application receives a physical key, nor do they verify macOS permissions. See [validation](docs/validation.md) for the release's tested scope.

MIT for MacKit's original code. Bundled third-party components retain their licenses; see [THIRD_PARTY.md](THIRD_PARTY.md).
