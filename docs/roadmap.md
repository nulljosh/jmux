# jmux roadmap

## Gap matrix (2026-11-30)

Compared against cmux (direct rival, macOS 14+), herdr, Termius, Prompt 3, Core Shell and Secure ShellFish (Mac App Store).
Ordered by what you touch every day first, polish before novelty. One row per minor version.

| # | Gap | Who has it | Size | Version | Status |
|---|-----|-----------|------|---------|--------|
| 1 | Toolbar in the titlebar: sidebar toggle, notifications bell with badge, new workspace | cmux, Termius | S | 0.3.0 | done |
| 2 | Strong selected row + a status line per workspace (running command, "Done", latest note, dimmed once read) | cmux | S | 0.4.0 | done |
| 3 | Dirty-tree marker on the branch (`main*`) | cmux | S | 0.5.0 | done |
| 4 | Pane header: current command / title, split and close buttons, unread dot | cmux, Prompt 3 | M | 0.6.0 | done |
| 5 | Command palette (⇧⌘P): fuzzy search over actions and workspaces | cmux, Termius | M | 0.7.0 | done |
| 6 | Open a workspace that runs a command (`jmux new --cmd`, `jmux ssh host`) | cmux, Termius, Core Shell | S | 0.8.0 | done |
| 7 | Linked pull request number + state on the branch line (via `gh`, when installed) | cmux | M | 0.9.0 | done |
| 8 | Agent state per pane: working, blocked, idle (not just "rang") | herdr | M | 4.3.0 | done |
| 9 | Wait until another pane is blocked: `jmux wait <pane>`, so agents can coordinate | herdr | S | 4.4.0 | done |
| 10 | Detach and reattach: panes keep running when the window closes | herdr | L | 6.0.0 | done |
| 11 | Saved ssh machines in one combined list | herdr, Termius | M | later | — |
| — | In-app browser pane (port chips open in it) | cmux | L | 4.0.0 | done |

Skipped on purpose: SFTP / vaults / cloud sync (Termius), AI autocomplete (Termius), Vision Pro (Prompt).

## Gap research (2026-12-10)

Compared against cmux 0.65 (CHANGELOG, docs, CLI tree), herdr, Warp, Ghostty and tmux. Ranked by daily use with several Claude Code agents. Almost every item can be proven over the socket by `qa.sh`.

Kept on purpose: macOS 13 support and Apache 2.0 (cmux needs macOS 14 and is GPL).
Skipped on purpose: cloud VMs, billing and teams, MDM, localization, importing browser cookies.

## Releases to v10 (updated 2026-12-10)

| Version | What | Status |
|---|---|---|
| 2.0.0 | Brand kit + design system; Download for Mac | done |
| 3.0.0 | Tabs inside a pane; Settings window (⌘,) | done |
| 4.0.0 | Browser pane; port chips open in it | done |
| 4.1.0 | Rename tab (⇧⌘T), ⌘⌫ clears the line, ⌘B fixed, Apache 2.0 | done |
| 4.2.0 | ⇧⌘R selects the workspace name; themed rename field | done |
| 4.3.0 | Agent state per pane: working, needs you, idle (Claude hooks + `jmux agent`) | done |
| 4.4.0 | `jmux wait <pane> --until blocked\|idle` | done |
| 4.5.0 | Read any pane by id (`read-screen --lines N`), `set-status` / `set-progress` / `log`, `--json` | done |
| 4.6.0 | Agent-to-agent messages with an inbox (queued, delivered) | done |
| 4.7.0 | `jmux hooks setup` + Settings → Agents: Claude Code hooks and Codex notify (Gemini later) | done |
| 4.8.0 | Pane keys: ⌥⌘arrows focus, ⌃⌘arrows resize, ⌃⌘L last workspace; ⌘W twice on a busy agent, ⌘Z reopens | done |
| 4.9.0 | Paste an image as a file path; ⌘-click file:line, folders and URLs; OSC 9;4 progress | done |
| 4.10.0 | Prompt marks: ⌘↑/⌘↓ jump between prompts and agent turns; ⌘K clears scrollback; ⇧⌘G fixed | done |
| 4.11.0 | bash shell integration (cwd, titles, rings); ^C works when jmux is started from a script; CI QA required again | done |
| 5.0.0 | DMG, Homebrew cask (tap in this repo), `keybind =` config, palette built from the menu, release "latest" fix | done |
| 5.1.0 | Agent resume on relaunch (`claude --resume` from the saved session id, `jmux resume` for others), scrollback restore | done |
| 5.2.0 | Auto-name workspaces from the first prompt (local guess, or `auto-name-command`); a hand-set name always wins | done |
| 5.3.0 | Decisions panel (⇧⌘I "Waiting on you"): Allow, Deny, reply; `jmux allow / deny / reply / waiting` | done |
| 6.0.0 | Detach and reattach (`detach = true`): jmuxd owns the shells; panes reattach with their output after quit, crash or update | done |
| 6.1.0 | Search every pane's scrollback (⌥⌘F), newest first; picking a match scrolls to it | done |
| 6.2.0 | Workspace groups (headers), pins (stay on top) and badge colours; right-click or `jmux pin / color / group` | done |
| 6.3.0 | Worktree workspaces: `jmux worktree <branch>` makes a git worktree and a workspace on it, grouped with its repo; `jmux worktree remove` | done |
| 7.0.0 | Diff and review pane (⌥⌘D): uncommitted diff with untracked files, line comments sent to the agent as one message | done |
| 7.1.0 | Preview pane: markdown rendered, images, text with line numbers; follows the file; ⌘-click .md/images or `jmux preview` | done |
| 7.2.0 | Claude Code teammates as native splits: `tmux = true` puts a tmux stand-in on PATH (split, send-keys, capture, respawn, titles, formats) | done |
| 8.0.0 | Browser automation for agents: `jmux browser` open, snapshot with refs, click, fill, press, eval, console, wait, screenshot | done |
| 8.1.0 | jmux for iPhone: pair by QR (TLS with a pre-shared key, Bonjour), see every agent, answer blocked ones, read and type into panes | done |
| 8.2.0 | Events stream and automations; project commands from `jmux.json` in the palette | done |
| 8.3.0 | Broadcast typing; several windows; break, join and swap panes | done |
| 9.0.0 | Remote machines: ssh workspaces relay agent hooks; saved hosts in one list | done |
| 9.1.0 | Theme gallery, automatic light and dark, quick terminal on a hotkey | done |
| 9.2.0 | Keep the Mac awake while agents work; session recording (asciicast) | done |
| 10.0.0 | New renderer, hidden panes stop drawing, kitty keyboard and graphics protocols | done |
| 11.0.0 | Claude plan meter: status line in, sidebar meter, split by workspace, prompts held near the limit and sent after the reset | done |
| 12.0.0 | Session vault: every Claude Code session searchable (prompts and replies); resume, fork, or fork from any prompt | done |
| 13.0.0 | Tasks: a checklist becomes agents in worktrees, a few at a time; merge ticks the line, conflicts back out; a supervisor agent | done |
| 14.0.0 | Fleet: other Macs' agents in the sidebar over the iPhone link; read, allow, deny, reply and type from here | done |
| 15.0.0 | Plugins: scripts that put badges and actions on each workspace's row, xbar-style; CI and TODO examples | done |
| 16.0.0 | Side panel: TUIs on the right that stay across workspaces; follow items get a copy per workspace in its folder | done |
| 17.0.0 | Plans: a planner agent writes the task checklist from a goal; review or edit it, then run it (or --go) | done |
| 18.0.0 | Simulator pane: an iOS Simulator's screen beside the agent, booted headless; `jmux sim run` builds, launches and screenshots | done |
| 19.0.0 | Touch the simulator: `jmux sim tap / swipe / type / key / button`, and click, drag and type in the pane (jmux-simhid, through SimulatorKit) | done |
| 20.0.0 | The simulator by name: `jmux sim ui` reads the accessibility tree; tap, fill and wait by label; Inspect outlines elements in the pane | done |
| 21.0.0 | Mac apps by name: `jmux mac ui / click / fill / type / key / menu / wait / shot / log / allow` through jmux-ax (Accessibility API, background apps, no mouse); off-limits apps; signed with jmux's own certificate so the permission survives updates | done |
| 22.0.0 | Flows: `jmux flow run` replays sim and mac steps from a text file and stops at the first failure with a screenshot; `jmux flow save` keeps an agent's steps; Record in the simulator pane turns taps into steps by name | done |
| 23.0.0 | Visual checks: `jmux sim match` and `jmux mac match` compare the screen with a saved picture (saved the first run), leave out the status bar, and write a diff picture when it changed; a flow step too | done |
| 24.0.0 | Flows in CI: `jmux test` runs a folder of flows with a line each, exits 1 on a failure, starts a hidden jmux when none is running, writes JUnit and GitHub annotations; a workflow runs the iPhone app's flows on a GitHub Mac | done |
| 25.0.0 | Any language: `jmux run <file>` picks its tool by extension (about 50 languages), jmux.json runners or shebang, in a reused pane; pages, Markdown and flows open the right way; `jmux repl <lang>` keeps a REPL pane per language | done |
| 26.0.0 | Web steps in flows: `browser open`, `click`, `fill`, `press`, `wait`, `back`, `reload` and `screenshot` replay and check like sim and mac steps; labels find their fields; an agent's browser steps save as a flow; `jmux test` runs web flows with no simulator | done |
| 27.0.0 | The flow language: `set` and `${NAME}` (else the environment), `secret` from the Keychain (hidden in output), `include`, `repeat N … end`, and `expect text|value|count` for the browser and the simulator, from flows and the CLI | done |
| 28.0.0 | Flow repair: a missed label names the closest match on the simulator, a Mac app or a page; `jmux flow fix` rewrites the line and runs again until it passes | done |
| 29.0.0 | Device matrix: `jmux test --devices --appearance --text` runs every flow on every setup (one at a time; parallel waits for a Mac with the memory for it), `jmux sim textsize`, a contact sheet of every screen, one JUnit report with a suite per setup | done |
| 30.0.0 | Accessibility audit: `jmux sim audit` finds unlabeled controls, tap targets under 44 points and low-contrast text (WCAG AA from the screenshot), exits 1, and is a flow step | done |
| 31.0.0 | App Store screenshots: `jmux shots` runs flows per device with a clean status bar, saves each last screen at its App Store size plus a framed, captioned copy, and uploads with `asc` | done |
| 32.0.0 | Logs and crashes: `jmux sim log` streams the apps' log in a pane, `jmux sim crashes` reads crash reports with function, file and line, and a failing flow step names the crash | done |
| 33.0.0 | Network: `jmux sim net` logs the app's requests in a pane and passes them to an upstream; `jmux sim mock` and a flow's `mock` step answer routes from files; apps get the address as JMUX_API | done |
| 34.0.0 | Performance: `jmux sim perf` times the first screen and reads memory; `perf launch < 2s` and `perf memory < 300MB` flow steps fail the build over budget (frame drops need Instruments, not done) | done |
| 35.0.0 | Flows from a sentence: `jmux flow gen "sign up and open settings"` searches the app by name (three taps deep, fields filled, no destructive taps), saves the flow and replays it | done |
| 35.1.0 | Restarts keep the mock server: every launch jmux makes passes `JMUX_API`; `jmux sim relaunch` on the CLI | done |
| 36.0.0 | What cmux had and jmux lacked: `jmux <folder>` opens one (and starts jmux), `jmux review --branch` and `--staged`, `jmux top` for processor and memory per workspace, `jmux close` with a guard for busy agents | done |
| 37.0.0 | Undo a turn: jmux saves the files as each agent turn starts (a commit on refs/jmux/turns, nothing in your branches); `jmux turns`, `jmux undo [turn]`, `jmux review --last-turn` | done |
| 38.0.0 | Hibernate an idle agent to free its memory and wake it with its session: `jmux hibernate`, `jmux wake`, `hibernate-after` minutes out of sight | done |
| 39.0.0 | Gemini CLI reports through hooks, and agents without hooks (OpenCode, Aider, Amp and more) show working and idle from their output: `detect-agents` | done |
| 40.0.0 | Files pane: `jmux files [folder]` (⌥⌘O) browses a folder with git state and a filter; a click previews the file | done |
| 41.0.0 | Every agent shows how long it has been in its state, in the sidebar and in `jmux agents`, with its last event; the longest wait comes first | done |
| 42.0.0 | New worktrees start with the repo's `node_modules` as APFS clones, so nothing reinstalls and the copies share disk space; `worktree-copy` names other ignored files | done |
| 43.0.0 | `jmux issue 12` opens a worktree with an agent on that GitHub issue; `jmux issues` lists them | done |
| 44.0.0 | `jmux wait <pane> --text "ready on"` waits until those words show up in a pane and prints the line | done |
| 45.0.0 | Saved layouts: `jmux layout save web` keeps a workspace's splits, sizes, tabs and folders; `jmux layout open web ~/code/shop` opens them over another folder | done |
| 46.0.0 | `jmux worktree setup "uv sync"` runs a command in each new worktree before its agent starts; a reply to Claude's permission question now arrives (Escape, then the words) | done |
| 47.0.0 | `jmux cost` shows what each Claude session cost today, this week or this month, by session, project or day, at API prices | done |
| 48.0.0 | `jmux schedule "every weekday 9:00" "update the dependencies"` starts an agent with that prompt on time, reuses it next time, and skips a run that was missed by hours | done |
| 49.0.0 | `jmux doctor` checks the app, its command, agents, hooks, git, `gh`, Xcode and permissions, with the command that fixes each; the first launch says hello | done |
| 50.0.0 | `jmux test --video` saves an mp4 of each simulator flow, or only of the failed ones; `docs/dev/versions.md` lists every version | done |
| 51.0.0 | `--budget 2 --total 10`: what a task and a run may spend; at the limit the agent is interrupted and asks for more | done |
| 52.0.0 | `jmux tasks check "npm test"`: a task is done when that passes in its worktree; a failure goes back to the agent | done |
| 53.0.0 | `jmux tasks retry 3 "claude --model opus"`, or `--then` to do it by itself once the retries are used up | done |
| 54.0.0 | A run survives quitting jmux; `jmux tasks resume` carries on | done |
| 55.0.0 | `- [ ] after 1, 2:` waits for those tasks; `--merge` lands a task once its check passes | done |
| 56.0.0 | `jmux tasks race "fix the login" --agents "claude, codex"`: keep the best, or the first to pass | done |
| 57.0.0 | `jmux bench` gives tasks that already landed to other agents and compares them | done |
| 58.0.0 | `jmux tasks scores`: merged, passed first time, cost and time for each agent | done |
| 59.0.0 | `jmux tasks report`: the run in Markdown | done |
| 60.0.0 | Window → All Tasks; jmux's own `git status` no longer takes the index lock, which could fail an agent's commit | done |
| 61.0.0 | `jmux share`: a link with a key of its own lets someone else's jmux watch one workspace, for a while | done |
| 62.0.0 | `--control`: they can type in it and answer its agent too | done |
| 63.0.0 | Comments on a shared pane; `jmux comments give 2` hands one to the agent | done |
| 64.0.0 | `jmux handoff "what's left"`: a branch, its uncommitted changes and a note in one file; `jmux handoff take` carries on | done |
| 65.0.0 | Two worktrees changing the same file show it on their rows; `jmux overlaps` | done |
| 66.0.0 | `"tasks"` in `jmux.json`: limits for everyone who runs tasks there; `jmux trust` for its commands | done |
| 67.0.0 | `include signin USER=ada` runs `flows/shared/signin.flow`; `jmux flow list` | done |
| 68.0.0 | `jmux tasks note 3 "ask Bo"`, and comments on a task's pane, go into the report | done |
| 69.0.0 | `jmux standup`: what got done since the last working day, what's under way, what waits | done |
| 70.0.0 | `jmux share --project`: every workspace of the repo, the ones opened later too | done |
| 71.0.0 | Every `jmux test` is kept: `jmux runs`, `jmux runs show 12` | done |
| 72.0.0 | `--retries 1`, and `jmux runs flaky` | done |
| 73.0.0 | `jmux test --changed`, with `# covers: src/login/**` in a flow | done |
| 74.0.0 | `jmux test --shard 1/2`: every Mac works out its share by itself | done |
| 75.0.0 | `jmux cloud setup` writes a workflow for GitHub's Macs | done |
| 76.0.0 | `jmux test --cloud` runs this commit there, from a branch it removes after | done |
| 77.0.0 | Its results, pictures and videos join the history as one run | done |
| 78.0.0 | `jmux runs compare`: what broke, what's fixed, what got slower | done |
| 79.0.0 | Window → Test Runs | done |
| 80.0.0 | `jmux runs report --pr`, and the same as the job summary on GitHub | done |
| 81.0.0 | A pack is a folder with a `pack.json`: `jmux pack add ./my-pack` | done |
| 82.0.0 | `jmux pack add owner/repo@tag` | done |
| 83.0.0 | The review: what runs by itself, what runs when asked, then your yes | done |
| 84.0.0 | Themes in packs, colours only | done |
| 85.0.0 | Runners in packs | done |
| 86.0.0 | `include web-checks/sign-in URL=…`, without your Keychain or environment | done |
| 87.0.0 | `jmux pack sign`; an update needs the same signature | done |
| 88.0.0 | `jmux pack search`, and five packs to start | done |
| 89.0.0 | `jmux pack update` and `jmux pack back` | done |
| 90.0.0 | Window → Packs; `jmux pack new`, `check` and `submit` | done |
| 91.0.0 | `jmux ship 12`: the plan, and the first yes | done |
| 92.0.0 | A flow that fails on the code as it is | done |
| 93.0.0 | The fix, proven by the same flow | done |
| 94.0.0 | `jmux ship set check` and `devices` | done |
| 95.0.0 | `jmux ship set shots` | done |
| 96.0.0 | The diff with its proof, and the second yes | done |
| 97.0.0 | The pull request | done |
| 98.0.0 | GitHub's checks, back to the agent when they fail | done |
| 99.0.0 | The third yes: merge and release | done |
| 100.0.0 | Window → Ship, and the book | done |

## Toward v100 (big bets)

- ~~Orchestrator: a supervisor agent that plans, spawns, waits on, reviews and merges other agents, built on wait, messages and events.~~ Shipped in 13.0.0 as tasks, and in 17.0.0 a planner writes the checklist from a goal.
- ~~One window for a fleet: this Mac, the M4 mini and the Pi as remote owners, with one combined agent list.~~ Shipped in 14.0.0 for Macs; the Pi needs a jmux that runs on Linux first.
- iPhone companion: push, inline replies and approvals. Alerts are built and tested (sealed on the Mac, carried by `site/push.js`, opened on the phone); they need an Apple push key on the relay, then TestFlight.
- ~~Session vault: searchable history of every agent session; fork from any turn.~~ Shipped in 12.0.0 for Claude Code; Codex sessions next.
- ~~Scriptable sidebars, a right-side dock for TUIs, plugins.~~ Plugins shipped in 15.0.0, the dock as the side panel in 16.0.0.
- Agents that see and touch apps: ~~simulator pane~~ (shipped in 18.0.0: see, build, run, open links), ~~taps and typing~~ (19.0.0), ~~by name~~ (20.0.0), ~~Mac apps by name~~ (21.0.0), ~~flows: record, save and replay~~ (22.0.0), ~~visual checks~~ (23.0.0), ~~flows in CI~~ (24.0.0), ~~any language~~ (25.0.0); next: menu items in background apps, checked against a real app once jmux has Accessibility here.
- ~~Usage-aware scheduling: the Claude plan meter per workspace; pause or queue agents near the limit.~~ Shipped in 11.0.0.

## Roadmap to v1000 (updated 2026-12-17)

jmux is a terminal where agents can see, touch, run and test what they build. Each major release is one feature that ships with headless checks, a landing chapter and green CI. v100 shipped on 2026-12-16. Past it the numbers mark eras, not dates: each era is ten blocks of ten, and the first block of each is written out below before work on it starts.

Rules for the road: every feature has a headless test before it ships; macOS 13 on Intel keeps working as long as Apple allows; local first, cloud optional; the core stays free and open source; no feature that needs a person to babysit it.

### v26 to v40, one release each

| Version | Release |
|---|---|
| ~~26~~ | ~~Web steps in flows: `browser open`, `click`, `fill`, `wait`, so one flow covers a web page, the iPhone app and a Mac app~~ (shipped) |
| ~~27~~ | ~~Flow language: `expect` (text, value, count), variables and `${ENV}`, secrets from the Keychain, `include other.flow`, `repeat`~~ (shipped) |
| ~~28~~ | ~~Flow repair: when a step misses because a label changed, name the closest match; `jmux flow fix` rewrites the line~~ (shipped) |
| ~~29~~ | ~~Device matrix: `jmux test --devices "SE, Pro Max, iPad"` plus dark mode and large text, in parallel, with a contact sheet of every screen~~ (shipped, one setup at a time) |
| ~~30~~ | ~~Accessibility audit: `jmux sim audit` finds unlabeled buttons, tap targets under 44 points and low-contrast text, as flow steps too~~ (shipped) |
| ~~31~~ | ~~App Store screenshots: flows run per required size with a clean status bar, captions and frames, uploaded with `asc`~~ (shipped) |
| ~~32~~ | ~~Logs and crashes: a pane with the app's log stream and symbolicated crashes, linked to the flow step that caused them~~ (shipped) |
| ~~33~~ | ~~Network: watch the simulator's HTTP traffic in a pane; `mock GET /api/user user.json` in a flow~~ (shipped) |
| ~~34~~ | ~~Performance: launch time, memory and frame drops from a flow run, with budgets that fail the build~~ (shipped, without frame drops) |
| ~~35~~ | ~~Agents write flows: `jmux flow gen "sign up and open settings"` explores the app by name and saves a flow that passes~~ (shipped) |
| 36 | Localization: run flows in other languages and pseudo-locales; flag clipped and overlapping text from the screenshots |
| 37 | Android emulator pane with the same verbs (`jmux emu tap "Sign in"`), through adb and the UI dump; runs in CI and on the M4 |
| 38 | Real iPhones over USB and Wi-Fi with devicectl: install, launch, screenshots, logs; taps through a test runner |
| 39 | iPhone companion: push when an agent needs you, approve or answer from the lock screen |
| 40 | Linux jmux: a headless core so the Pi and Linux CI join the fleet and run flows against web and Android |

### v41 to v100, in blocks

- **41 to 50, the editor:** a code pane with syntax colours and language servers, jump from a failing step or compiler error to the line, inline edits that become review comments for the agent.
- ~~**51 to 60, supervisor 2:** agents you can leave alone: spending limits, checks, retries, order, races, a bench, scores, a report and a window.~~ Shipped in 60.0.0.
- ~~**61 to 70, teams:** share a workspace or a project, comment, hand a branch over, hear about two agents in one file, settings and flows that live in the repo, a standup.~~ Shipped in 70.0.0.
- ~~**71 to 80, runs in the cloud:** flows on GitHub's Macs, a history with video, flaky flows, only what a diff touches.~~ Shipped in 80.0.0. Linux was left out: jmux is a Mac app.
- ~~**81 to 90, the catalog:** signed plugins, themes, runner packs and flow packs, installed with one command.~~ Shipped in 90.0.0.
- ~~**91 to 100, issue to App Store:** an agent takes an issue, shows it with a flow, fixes it, proves it and opens the pull request, with a person approving three gates (plan, diff, release).~~ Built in 100.0.0, and checked from end to end against a stand-in GitHub. Still to do: the first real issue of a real app, with Joshua's three yeses.

**The book** is `docs/book/`: a preface, thirteen chapters and a word list. `scripts/book.py` makes `site/book/` from it and fails when a major version isn't in any chapter's `covers:` line; `scripts/book-pdf.swift` prints the PDF.

### 100.1.0, What's New (branch `whats-new`, paused 2026-12-26)

The panel is built: it opens when a check finds an update, once after an update, and from the jmux menu. Left to do:

- [ ] QA: the seven What's New checks passed. Four `restore:` checks in `qa/1-terminal.sh` (name, selected, 3 panes, fractions) failed in the one full pass; the old v100 build passed that section twice. Rerun, and find out whether it's a flake or this branch. Then `qa/9-ship.sh`.
- [ ] The Mac Mini has no Metal compiler, so `./build.sh` fails there: `xcodebuild -downloadComponent MetalToolchain`. Test builds worked with a copy of SwiftTerm whose `Shaders.metal` is `.copy` instead of `.process`.
- [ ] `scripts/bump.py 100.1.0`, then the landing page (pill, check count, footer) and versions.md.
- [ ] Pull request, green CI, merge, `scripts/release.sh`, write real release notes (the panel shows them), deploy the site with the new privacy line.
- [ ] App Store: Joshua asked to submit. `asc apps list` showed no jmux app on 2026-12-26. The Mac app runs shells and isn't sandboxed, so the iPhone app in `ios/` is the likely one; it needs a store record first.
- [ ] Signing split: `build.sh` signs with the local "jmux Signing" certificate, while notarized builds use Developer ID. macOS ties the Screen Recording and Accessibility grants to the certificate, so switching between the two builds breaks both grants. Pick one signing identity for every build, then re-grant once.
- [ ] `/save` after it ships.

### v100 to v1000, eras of a hundred

First, before 101: the first real `jmux ship` (ergot#47, with Joshua's three yeses) and the Apple push key, so the iPhone can give those yeses.

**101 to 200, ship**, in blocks:

- **101 to 110, TestFlight:** archive and sign from a ship, upload with `asc`, wait for processing, add testers, and a flow that runs on the build testers get.
- **111 to 120, App Store review:** submit from the Ship window, read a rejection, hand it to the agent as an issue, answer the reviewer, resubmit.
- **121 to 130, release notes and store copy:** written from the diff and the plan, in each store language, checked for length and claims the app can't back up.
- **131 to 140, staged rollouts:** phased release on the store, crash and hang rates watched from the first day, a pause and a rollback that ask you first.
- **141 to 150, Mac apps:** the same road for a Mac app: notarize, staple, a GitHub release, the app's own updater, and Sparkle feeds.
- **151 to 160, web deploys:** Cloudflare, Vercel and Netlify previews per ship, a flow against the preview, promote on your yes.
- **161 to 170, many apps at once:** one Ship window over every repo, with a queue, a daily digest and a cost per release.
- **171 to 180, regressions:** a crash after release becomes an issue with a repro flow, and ship starts on it once you say so.
- **181 to 190, versions and changelogs:** semver from what the diff changed, tags, and a changelog people want to read.
- **191 to 200, the ship book:** a second book, from issue to App Store, written from real ships.


- **100s, ship:** TestFlight and App Store submission, answers to review notes, release notes from the diff, staged rollouts watched for crashes, the same for Mac and web deploys.
- **200s, organizations:** accounts, roles, audit logs, single sign-on, policies for what agents may touch, shared fleets.
- **300s, every platform:** watchOS, tvOS and visionOS simulators, Windows apps, every major browser engine, game engines in a pane.
- **400s, autonomy:** agents with standing goals, nightly exploratory testing that files bugs with a repro flow, flows that heal themselves, dependency upkeep.
- **500s, understanding:** a map of every app's screens and paths learned from flows, coverage of what's tested, the impact of a change before it lands.
- **600s, the physical world:** device labs, simulated location, motion, camera input and Bluetooth, hardware in the loop.
- **700s, open protocol:** the jmux socket as a published spec other terminals and editors speak, SDKs, a hosted API.
- **800s, scale:** thousands of agents per team, scheduling across fleets, shared build and flow caches, cost control.
- **900s, trust:** signed provenance for every change an agent makes, reproducible runs, formal checks on the flows that matter most, an audit a person can read.
- **1000:** describe an app; agents build it, test it on every platform, ship it and keep it healthy, and people approve what matters.

## Ingested 2026-12-07
