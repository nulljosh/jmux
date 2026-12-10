<p align="center"><img src="docs/icon.png" width="80" alt="jmux icon"></p>

<p align="center">
<a href="https://github.com/nulljosh/jmux/actions/workflows/ci.yml"><img src="https://github.com/nulljosh/jmux/actions/workflows/ci.yml/badge.svg" alt="CI"></a>
<img src="https://img.shields.io/badge/macOS-13%2B-black?logo=apple" alt="macOS 13+">
<img src="https://img.shields.io/badge/Swift-5.9-F05138?logo=swift&logoColor=white" alt="Swift 5.9">
<a href="LICENSE"><img src="https://img.shields.io/badge/license-Apache%202.0-blue" alt="Apache 2.0"></a>
<a href="https://github.com/nulljosh/jmux/releases/latest"><img src="https://img.shields.io/github/v/release/nulljosh/jmux" alt="Release"></a>
</p>

<p align="center"><b>Every agent. One window.</b> A vertical-tab terminal that tells you which coding agent needs you.<br>Native AppKit + SwiftUI on <a href="https://github.com/migueldeicaza/SwiftTerm">SwiftTerm</a>. No Electron.</p>

<p align="center"><img src="site/img/hero.png" alt="jmux with four workspaces in the sidebar, an agent pane asking a question and two split terminals"></p>

## Features

- **Sidebar workspaces.** Name (taken from the agent's first prompt until you set one), git branch (`*` if dirty), PR number, folder, listening ports, and a one-line status. ⇧⌘R renames the current one in place. Right-click to pin one to the top, colour its badge or put it in a group.
- **Agent state.** Each pane shows whether its agent is working, needs you or is idle, in the sidebar and the pane header. A workspace with a blocked agent turns orange. Claude Code hooks set it, and `jmux agent` sets it for any other agent. `jmux wait` lets one agent wait for another, and `jmux msg` hands it a message through its Stop hook instead of typing over its work.
- **Answer from anywhere.** The notifications panel (⇧⌘I) lists every agent waiting on you with Allow, Deny and a reply box, and so do `jmux allow`, `deny` and `reply`.
- **Attention rings.** Bell, OSC 9 / 99 / 777, `jmux notify` or a Claude Code hook rings the pane, lights its workspace and badges the Dock. Long commands ring when they finish.
- **Browser pane.** Click a port chip and the page opens beside your terminal. A dev server that isn't up yet loads when it is. ⌘R reloads.
- **⌘-click anything.** A localhost link opens in a browser pane, `file.swift:42` opens in your editor (`editor = code -g {file}:{line}` in the config), a folder opens in Finder.
- **Paste screenshots.** ⌘V with an image on the clipboard saves it and pastes the path, so an agent can read it. Copied files paste as paths too.
- **Review the agent's work.** ⌥⌘D (or `jmux review`) opens the uncommitted diff beside the agent. Click any line to comment, then send the comments to the agent as one message.
- **Preview files.** ⌘-click a markdown file or an image (or run `jmux preview <file>`) to open it rendered beside the shell. It refreshes whenever the file is saved. `preview = off` sends them to your editor instead.
- **A workspace per branch.** `jmux worktree feature-x` checks the branch out in its own git worktree beside the repo and opens a workspace there, grouped with the repo, so several agents can work on separate branches at once. `jmux worktree remove` cleans it up and keeps the branch.
- **A browser agents can use.** `jmux browser open <url>` opens a page in a pane; `snapshot` lists its headings and controls with refs (e1, e2…), then `click`, `fill`, `press`, `eval`, `console`, `wait` and `screenshot` act on it. An agent can check its own web app without a separate browser tool.
- **Claude Code teams as splits.** With `tmux = true`, panes get a `tmux` that speaks to jmux, so tools that drive tmux panes, like Claude Code's agent teams, open their teammates as native jmux splits, named in each pane's header.
- **Shells that outlive the app.** With `detach = true`, every shell runs in a small helper (`jmuxd`), so quitting, a crash or an update leaves your agents running and jmux reattaches to them, output and all.
- **Splits that remember.** Layout, sizes, folders and recent text restore on relaunch, and Claude Code picks its session back up (`claude --resume`). Zoom any pane.
- **Tabs in any pane.** ⌘T opens one, ⇧⌘T renames it, ⌃⇥ cycles.
- **Command palette** (⇧⌘P), **notifications panel** (⇧⌘I), **jump to unread** (⇧⌘U), **find** (⌘F), **search every pane** (⌥⌘F).
<p align="center"><img src="site/img/palette.png" width="560" alt="Command palette filtering to Split Right and Split Down"></p>

- **Scriptable.** A CLI over a Unix socket drives workspaces, splits and keystrokes. Silent no-op outside jmux.
- **Updates itself.** Settings → Check for Updates downloads the latest release, swaps it in and relaunches.
- **Runs what you run.** Claude Code, Codex, Aider, Gemini CLI, a plain build. Reads your Ghostty config. No account, no telemetry.

## Install

```sh
brew tap nulljosh/jmux https://github.com/nulljosh/jmux
brew install --cask jmux
```

Or download `jmux.dmg` from the [latest release](https://github.com/nulljosh/jmux/releases/latest) and drag it to Applications. To build it yourself (Xcode 15+): `git clone https://github.com/nulljosh/jmux && cd jmux && ./build.sh install`, which installs `~/Applications/jmux.app` and `~/.local/bin/jmux`. macOS 13 or later, Apple Silicon or Intel.

## Use

```sh
jmux new ~/code/api api --cmd "npm run dev"   # workspace that runs a command
jmux ssh build-box                            # workspace on a remote machine
jmux split down
jmux browse 3000                              # open localhost:3000 in a browser pane
jmux send 'npm test\n'                        # type into the focused pane
jmux notify "Build" "Tests passed"            # ring this pane
jmux agent working                            # mark this pane's agent: working, blocked, idle or off
jmux wait 2 && jmux send 'review it\n'        # wait until workspace 2's agent stops working, then act
jmux read 2 --lines 40                        # what workspace 2's agent last printed
jmux status "running migrations"; jmux progress 40%   # a line and a bar in the sidebar
jmux list --json                              # workspaces, panes, agents and status for scripts
jmux msg 2 "tests pass on my side, rebase"   # message workspace 2's agent: typed now if idle, else at its next stop
```

Wire up Claude Code and Codex in one step: `jmux hooks setup`, or Settings → Agents → Set Up. It adds the hooks below to `~/.claude/settings.json` and a `notify` line to `~/.codex/config.toml`, keeps your other hooks, and saves the old file as `.jmux-backup`. `jmux hooks remove` takes them out again. By hand:

```json
"hooks": {
  "UserPromptSubmit": [{ "hooks": [{ "type": "command", "command": "$HOME/.local/bin/jmux claude-hook || true" }] }],
  "PostToolUse":      [{ "hooks": [{ "type": "command", "command": "$HOME/.local/bin/jmux claude-hook || true" }] }],
  "Notification":     [{ "hooks": [{ "type": "command", "command": "$HOME/.local/bin/jmux claude-hook || true" }] }],
  "Stop":             [{ "hooks": [{ "type": "command", "command": "$HOME/.local/bin/jmux claude-hook || true" }] }]
}
```

<details><summary>Keyboard shortcuts</summary>

| | |
|---|---|
| ⌘N | New workspace |
| ⌘D / ⇧⌘D | Split right / down |
| ⌘T / ⇧⌘T | New tab / rename tab |
| ⌃⇥ / ⌃⇧⇥ | Next / previous tab |
| ⇧⌘↩ | Zoom pane |
| ⌘W / ⇧⌘W | Close pane / workspace (press twice if an agent is still working) |
| ⌘Z | Reopen the last closed pane or workspace |
| ⌘1…⌘9 | Go to workspace |
| ⇧⌘] / ⇧⌘[ | Next / previous workspace |
| ⌘] / ⌘[ | Next / previous pane |
| ⌥⌘ arrows | Focus the pane in that direction |
| ⌃⌘ arrows | Resize the focused pane |
| ⌃⌘L | Back to the last workspace |
| ⇧⌘P | Command palette |
| ⇧⌘U | Jump to latest unread |
| ⇧⌘I | Notifications |
| ⇧⌘K | Mark all read |
| ⇧⌘R | Rename workspace |
| ⌘⌫ | Delete to line start |
| ⌘F / ⌘G / ⇧⌘G | Find / next / previous |
| ⌥⌘F | Search every pane, scrollback included |
| ⌥⌘D | Review changes: comment on the diff, send to the agent |
| ⌘↑ / ⌘↓ | Previous / next prompt or agent turn |
| ⌘K | Clear scrollback |
| ⌘B | Toggle sidebar |
| ⌘, | Settings |
| ⌘= / ⌘- / ⌘0 | Text size |

</details>

## Config

jmux reads `~/.config/ghostty/config`, then `~/.config/jmux/config` on top. Same `key = value` syntax:

```ini
command = fish               # what each pane runs; a line with spaces runs via /bin/sh -c
keybind = cmd+shift+y=split-right   # any menu action, by its title; =none frees a shortcut
detach = true                # shells live in jmuxd and keep running when jmux quits
tmux = true                  # a tmux stand-in, so Claude Code teammates open as jmux splits
resume-agents = false        # don't resume agents after a relaunch
restore-scrollback = false   # don't bring back each pane's recent text
auto-name-command = claude -p --model haiku "Title this task in 2 to 5 words"   # prompt on stdin; default is a quick local guess
theme = Catppuccin Mocha     # any Ghostty theme (Catppuccin Mocha ships with jmux)
font-family = Maple Mono NF  # a Nerd Font, for powerline prompts like starship
font-size = 14
```

## Develop

```sh
./build.sh   # build build/jmux.app
./qa.sh      # headless checks on a private socket, prints PASS/FAIL and screenshots (also runs in CI)
```

zsh (a `ZDOTDIR` shim), bash (an `--init-file` that loads your profile first) and fish (a `vendor_conf.d` file) report the folder and the running command. Your dotfiles are untouched.

Next up is in [roadmap.md](roadmap.md). Apache 2.0 licence.
