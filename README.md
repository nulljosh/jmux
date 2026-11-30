<p align="center"><img src="docs/icon.png" width="128" alt="vmux icon"></p>

# vmux

A vertical-tab terminal for running coding agents side by side — built for **macOS 13 Ventura**, where cmux doesn't run.

- **Vertical workspaces** — sidebar shows each workspace's name, git branch and directory
- **Splits** — ⌘D right, ⇧⌘D down, ⌘[ / ⌘] to move between panes
- **Attention rings** — a pane that rings (bell, OSC 9 / 99 / 777, or `vmux notify`) gets a blue ring, the sidebar row lights up, the Dock gets a badge, and you get a macOS notification when vmux is in the background
- **⇧⌘U** jumps to the most recent unread pane
- **CLI over a Unix socket** — script workspaces, splits and keystrokes
- Restores your workspaces and their directories on relaunch
- Native AppKit + SwiftUI on [SwiftTerm](https://github.com/migueldeicaza/SwiftTerm); no Electron

## Install

```sh
./build.sh install   # → ~/Applications/vmux.app and ~/.local/bin/vmux
```

Needs Xcode 15+ (Swift 5.9). Runs on macOS 13 and later.

## Keys

| | |
|---|---|
| ⌘N / ⌘T | New workspace |
| ⌘D / ⇧⌘D | Split right / down |
| ⌘W / ⇧⌘W | Close pane / workspace |
| ⌘1…⌘9 | Go to workspace |
| ⇧⌘] / ⇧⌘[ | Next / previous workspace |
| ⌘] / ⌘[ | Next / previous pane |
| ⇧⌘U | Jump to latest unread |
| ⇧⌘K | Mark all read |
| ⇧⌘R | Rename workspace |
| ⌘B | Toggle sidebar |
| ⌘= / ⌘- / ⌘0 | Font size |

## CLI

Inside a vmux pane, `vmux` is on your `PATH`:

```sh
vmux notify "Build" "Tests passed"   # ring this pane
vmux new ~/code/api api              # new workspace
vmux list
vmux split down
vmux send 'npm test\n'               # type into the focused pane
vmux rename "api server"
```

Outside vmux every command is a silent no-op, so it's safe in hooks and scripts.

## Claude Code notifications

Add to `~/.claude/settings.json` so a Claude Code session rings its pane when it needs you or finishes:

```json
"hooks": {
  "Notification": [{ "hooks": [{ "type": "command", "command": "$HOME/.local/bin/vmux claude-hook || true" }] }],
  "Stop":         [{ "hooks": [{ "type": "command", "command": "$HOME/.local/bin/vmux claude-hook stop || true" }] }]
}
```

Any tool that prints OSC 9 / 777 notifications (or just rings the bell) works without setup.

## Shell integration

zsh panes get a small `ZDOTDIR` shim that loads your normal config, then reports the working directory (OSC 7) and the running command as the pane title. Nothing in your dotfiles changes.

## QA

```sh
./qa.sh   # launches vmux off-screen on its own socket, drives it through the CLI, prints PASS/FAIL
```
