<p align="center"><img src="site/icon.png" width="80" alt="jmux icon"></p>

<p align="center"><a href="https://github.com/nulljosh/jmux/actions/workflows/ci.yml"><img src="https://github.com/nulljosh/jmux/actions/workflows/ci.yml/badge.svg" alt="CI"></a> <a href="https://github.com/nulljosh/jmux/releases/latest"><img src="https://img.shields.io/github/v/release/nulljosh/jmux" alt="Release"></a></p>

<p align="center"><b>Every agent. One window.</b><br>A Mac terminal that tells you which coding agent needs you.</p>

<p align="center"><img src="site/img/hero.png" alt="jmux with four workspaces in the sidebar: a pinned one where an agent is working beside a review of its diff and a test watcher, two grouped under acme-web, and one in orange that needs you"></p>

## What it does

**Watch and answer**
- Each workspace shows whether its agent is working, idle or needs you, and rings when it does.
- Allow, deny or reply from the panel, the CLI, the iPhone app or another Mac. Agents on ssh hosts report in too.
- Claude's and Codex's plan limits and what each session cost. Near Claude's limit, prompts wait for the reset.

**Run many at once**
- A checklist becomes agents in their own git worktrees, with budgets, tests to pass and merges.
- Race several agents on one task, or bench models on work you've already merged.
- Search, resume or fork any past Claude session. Schedule prompts. Get a standup of what got done.

**See the work**
- Browser, diff review and file preview panes. Comment on lines and send them to the agent.
- A live iOS Simulator and your Mac apps, which the agent can read, tap and type into.
- Plain-text flows that test iPhone, Mac and web, with visual, accessibility and speed checks, locally or in CI.

**A real terminal**
- Tabs, splits, a side panel, a quick terminal, themes and a command palette.
- Shells can outlive the app, and your layout comes back.
- Plugins, shareable packs, events, automations and a CLI for all of it.

Every feature, with its commands, is in the [guide](docs/guide.md).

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
jmux ssh build-box      # a workspace on another machine
jmux tasks start TODO.md  # an agent per checklist line
jmux test               # run every flow in flows/
```

## Build

```sh
./build.sh    # build/jmux.app
./qa.sh       # the headless checks CI runs
```

[The jmux Book](https://jmux.jaybulb.com/book/) · [Guide](docs/guide.md) · [Roadmap](docs/roadmap.md) · Apache 2.0
