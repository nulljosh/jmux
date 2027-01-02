# Architecture

jmux is a Mac terminal for running coding agents side by side. Workspaces sit in a vertical sidebar that shows whether each agent is working, idle or waiting for you. It is a Swift and AppKit app built on the SwiftTerm terminal library, with a shell script command line, a few small helper programs and an iPhone companion.

## How it runs

Mac app (macOS 13 and later): owns the workspaces, split panes and terminals, and draws the sidebar. It listens on a Unix socket for one request per connection, tab separated.

Command line: `bin/jmux` is a `sh` script that sends those requests. Every pane gets the socket path in its environment, so agents and their hooks can report state, open browser or preview panes and drive an iOS Simulator. Outside jmux most commands quietly do nothing.

Helpers: `jmuxd` owns the shells so they survive the app quitting or updating (turned on with `detach = true`). `jmux-simhid` sends touches and keys to a headless Simulator. `jmux-ax` reads and drives Mac apps through the Accessibility API.

iPhone app (iOS 16 and later): connects to the Mac over the local network with TLS, using a key shared by a QR code, and may only look, read, answer and type. Alerts are sealed on the Mac and opened on the phone.

Other Macs: the same kind of link lets another Mac's workspaces join your sidebar, or shares one workspace with someone else. `jmux ssh` opens a workspace on a remote host with the socket forwarded there.

## Files

| File | What it does |
|---|---|
| `Sources/jmux/AppDelegate.swift`, `AppState.swift` | App setup, workspaces, and answers to the command line |
| `Sources/jmux/SocketServer.swift` | The Unix socket protocol |
| `Sources/jmux/Sidebar.swift`, `Panes.swift`, `PaneView.swift` | Sidebar, split layout, terminal and browser panes |
| `Sources/jmux/Attention.swift`, `Hooks.swift`, `Detect.swift` | Agent state, notifications and agent integrations |
| `Sources/jmux/Tasks.swift`, `TaskLimits.swift`, `Planning.swift` | A checklist run as agents in separate git worktrees |
| `Sources/jmux/Ship.swift` | Takes a GitHub issue through plan, fix, checks and release, with approvals |
| `Sources/jmux/Review.swift`, `Checkpoints.swift` | Diff review pane and a snapshot of the repo before each agent turn |
| `Sources/jmux/Simulator.swift`, `Flows.swift`, `Audit.swift` | Simulator pane, plain text test flows, accessibility checks |
| `Sources/jmux/Usage.swift`, `CodexUsage.swift`, `Costs.swift` | Plan limit meter and per session cost history |
| `Sources/jmux/Remote.swift`, `Fleet.swift`, `Share.swift` | Network link for the phone, other Macs and shared workspaces |
| `Sources/jmux/Plugins.swift`, `Packs.swift` | Sidebar plugin scripts and installable bundles |
| `Sources/jmuxd/main.swift` | Keeps shells running and holds their recent output |
| `Sources/jmux-simhid/main.m`, `Sources/jmux-ax/main.swift` | Simulator input and Mac app control helpers |
| `ios/Sources/`, `ios/Shared/`, `ios/AlertService/` | iPhone app, code shared with the Mac, and the extension that opens sealed alerts |
| `site/worker.js`, `site/push.js` | Website Worker and the alert relay |
| `Resources/themes/` | Built-in terminal themes |
| `Casks/jmux.rb` | Homebrew cask served from this repo |

## Alerts

To reach a phone that is not on the network, the Mac posts a sealed message to a small relay at `/push` on the website. The relay holds the Apple push key, forwards the message to Apple, and stores and logs nothing. It cannot read the text.

## Where data lives

- `~/Library/Application Support/jmux/`: the socket, saved session layout, task runs and history, schedules, costs, paired phones and other Macs.
- `~/.config/jmux/`: your config file, layouts and plugins.
- Claude Code's own session files are read for the session search. Setting up agent hooks edits the settings of Claude Code or Codex and keeps a backup.

## Build and deploy

`./build.sh` runs `swift build` and assembles the app bundle with the helpers, the script and the themes. `./qa.sh` launches an off-screen copy with its own socket and stand-in tools, and drives it through the command line.

CI (`ci.yml`) builds once and runs the files in `qa/` four at a time on the same Mac. `release.yml` builds a universal zip and disk image for a version tag, unless notarized copies were already attached by `scripts/release.sh`. `flows.yml` runs the iPhone app's flows on a simulator by hand.

The site is deployed with Wrangler using `site/wrangler.toml`.
