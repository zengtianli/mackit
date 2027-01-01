# MacKit: one place for your Mac terminal, editor and keyboard configuration

**English** · [中文说明](../README.md) · [Full documentation](../README_EN.md)

A macOS dotfiles kit with an app and a command line. It installs, searches, edits and restores the configuration of zsh, Neovim, tmux, Ghostty, Yazi, Karabiner, Hammerspoon, yabai and skhd.

<p align="center"><img src="../docs/media/demo-en.gif" width="800" alt="MacKit: find, edit and restore terminal, editor and desktop shortcut settings"></p>

## Install

From source, for the command line. Needs Python 3.11 or later and Git:

```bash
git clone https://github.com/zengtianli/mackit.git ~/.local/share/mackit
cd ~/.local/share/mackit
./install.sh            # show what would change
./install.sh --apply    # back up, then install
```

Or download the app from the [latest release](https://github.com/zengtianli/mackit/releases/latest). macOS 14 or later, Apple Silicon. The app is signed with a Developer ID and notarized by Apple. Its window is in Chinese.

## What it does

- Every custom shortcut of a component sits in its own keymaps file. Search by key or by purpose, then open the line that defines it.
- Installing shows the changes first and backs up what you had. `mackit restore` brings it back.
- The app and the `mackit` command share one engine, so anything you can do in a window you can script.

[Website](https://mackit.tianli.cyou/) (Chinese) · [Shortcut handbook](https://mackit.tianli.cyou/keys.html) (Chinese) · [Releases](https://github.com/zengtianli/mackit/releases) · [Report an issue](https://github.com/zengtianli/mackit/issues)

Made by [Tianli Zeng](https://tianli.cyou/en)

MIT license. Bundled components keep their own licenses, listed in [THIRD_PARTY.md](../THIRD_PARTY.md).
