<p align="center"><img src="docs/icon.png" width="80" alt="jmux icon"></p>

<p align="center">
<a href="https://github.com/nulljosh/jmux/actions/workflows/ci.yml"><img src="https://github.com/nulljosh/jmux/actions/workflows/ci.yml/badge.svg" alt="CI"></a>
<img src="https://img.shields.io/badge/macOS-13%2B-black?logo=apple" alt="macOS 13+">
<img src="https://img.shields.io/badge/iOS-16%2B-black?logo=apple" alt="iOS 16+">
<img src="https://img.shields.io/badge/Swift-5.9-F05138?logo=swift&logoColor=white" alt="Swift 5.9">
<a href="LICENSE"><img src="https://img.shields.io/badge/license-Apache%202.0-blue" alt="Apache 2.0"></a>
<a href="https://github.com/nulljosh/jmux/releases/latest"><img src="https://img.shields.io/github/v/release/nulljosh/jmux" alt="Release"></a>
</p>

<p align="center"><b>Every agent. One window.</b> A vertical-tab terminal that tells you which coding agent needs you.<br>Native AppKit + SwiftUI on <a href="https://github.com/migueldeicaza/SwiftTerm">SwiftTerm</a>. No Electron.</p>

<p align="center"><img src="site/img/hero.png" alt="jmux with four workspaces in the sidebar: a pinned one where an agent is working beside a review of its diff and a test watcher, two grouped under acme-web, and one in orange that needs you"></p>

## What it does

- **Agent state at a glance.** Each workspace shows whether its agent is working, idle or needs you, and rings when it does.
- **Answer from anywhere.** Allow, deny or reply from the notifications panel, the CLI, another Mac, or the iPhone app.
- **Browser, diff and preview panes.** Your dev server, the agent's diff and rendered files, right beside the shell.
- **An iPhone beside the agent.** A live iOS Simulator pane the agent can see, tap and type into by label.
- **Flows.** Plain-text tests across the simulator, Mac apps and web pages, run locally or in CI, on every device, in light and dark.
- **Tasks.** A checklist becomes agents in their own git worktrees, a few at a time.
- **Shells that outlive the app.** Quit, crash or update, and your agents keep running.

The full list is in the [guide](docs/guide.md).

## Install

```sh
brew tap nulljosh/jmux https://github.com/nulljosh/jmux
brew install --cask jmux
```

Or grab `jmux.dmg` from the [latest release](https://github.com/nulljosh/jmux/releases/latest). macOS 13 or later.

## Use

```sh
jmux hooks setup        # let Claude Code report to jmux
jmux new ~/code/api     # a workspace
jmux browse 3000        # localhost:3000 beside the shell
jmux sim open           # an iPhone beside it
jmux test               # run every flow in flows/
```

## Build

```sh
./build.sh    # build/jmux.app
./qa.sh       # the headless checks CI runs
```

[Guide](docs/guide.md) · [Roadmap](docs/roadmap.md) · Apache 2.0
