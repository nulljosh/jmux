<p align="center"><img src="docs/icon.png" width="128" alt="jmux icon"></p>

# jmux

A vertical-tab terminal for running coding agents side by side. Built for **macOS 13 Ventura** and later, native AppKit + SwiftUI on [SwiftTerm](https://github.com/migueldeicaza/SwiftTerm), no Electron.

**[jmux.jaybulb.com](https://jmux.jaybulb.com)**

## What it does

- **Workspaces in a sidebar.** Each row shows the name, git branch (with `*` when the tree is dirty), the pull request number, the folder, listening ports, and one status line: the latest notification, or what's running.
- **Splits that remember.** ⌘D / ⇧⌘D split, drag dividers, ⇧⌘↩ zooms one pane. Layout, sizes and folders come back on relaunch.
- **Attention rings.** A pane that rings the bell, prints an OSC 9 / 99 / 777 notification, or calls `jmux notify` gets a blue ring. Its workspace lights up, the Dock gets a badge, and macOS notifies you when jmux is in the background. A command that ran 15 s or more rings when it finishes.
- **Notifications panel** (⇧⌘I) and **jump to latest unread** (⇧⌘U).
- **Command palette** (⇧⌘P): fuzzy search over every action and workspace.
- **Find** (⌘F) in scrollback.
- **CLI over a Unix socket** to script workspaces, splits and keystrokes.
- **Reads your Ghostty config**: font, colours, palette and `theme`.

## Install

```sh
git clone https://github.com/nulljosh/jmux && cd jmux
./build.sh install   # → ~/Applications/jmux.app and ~/.local/bin/jmux
```

Needs Xcode 15+ (Swift 5.9).

## Keys

| | |
|---|---|
| ⌘N | New workspace |
| ⌘D / ⇧⌘D | Split right / down |
| ⇧⌘↩ | Zoom pane |
| ⌘W / ⇧⌘W | Close pane / workspace |
| ⌘1…⌘9 | Go to workspace |
| ⇧⌘] / ⇧⌘[ | Next / previous workspace |
| ⌘] / ⌘[ | Next / previous pane |
| ⇧⌘P | Command palette |
| ⇧⌘U | Jump to latest unread |
| ⇧⌘I | Notifications |
| ⇧⌘K | Mark all read |
| ⇧⌘R | Rename workspace |
| ⌘F | Find |
| ⌘B | Toggle sidebar |
| ⌘= / ⌘- / ⌘0 | Text size |

## CLI

Inside a jmux pane, `jmux` is on your `PATH`:

```sh
jmux notify "Build" "Tests passed"          # ring this pane
jmux new ~/code/api api --cmd "npm run dev" # workspace that starts a command
jmux ssh build-box --cmd "htop"             # workspace on a remote machine
jmux list
jmux split down
jmux send 'npm test\n'                      # type into the focused pane
jmux rename "api server"
jmux notes                                  # list notifications
```

Outside jmux every command is a silent no-op, so it's safe in hooks and scripts.

## Claude Code

Add to `~/.claude/settings.json` so a session rings its pane when it needs you or finishes:

```json
"hooks": {
  "Notification": [{ "hooks": [{ "type": "command", "command": "$HOME/.local/bin/jmux claude-hook || true" }] }],
  "Stop":         [{ "hooks": [{ "type": "command", "command": "$HOME/.local/bin/jmux claude-hook stop || true" }] }]
}
```

Any tool that prints OSC 9 / 777 notifications, or just rings the bell, works with no setup.

## Shell integration

zsh panes get a small `ZDOTDIR` shim that loads your normal config, then reports the folder (OSC 7) and the running command. Nothing in your dotfiles changes.

## QA

```sh
./qa.sh   # launches jmux off-screen on its own socket, drives it through the CLI, prints PASS/FAIL
```

44 checks: splits, restore after relaunch, real key events and menu shortcuts, notifications, ports, git dirty state, pull requests, the palette, and workspaces that run commands.

## Roadmap

See [roadmap.md](roadmap.md).
