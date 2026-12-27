# jmux guide

Everything jmux does, how to set it up, and how to build it. The short version is the [README](../README.md).

## Features

- **Sidebar workspaces.** Name (taken from the agent's first prompt until you set one), git branch (`*` if dirty), PR number, folder, listening ports, and a one-line status. ⇧⌘R renames the current one in place. Right-click to pin one to the top, colour its badge or put it in a group.
- **Agent state.** Each pane shows whether its agent is working, needs you or is idle, in the sidebar and the pane header. A workspace with a blocked agent turns orange. Claude Code hooks set it, and `jmux agent` sets it for any other agent. `jmux wait` lets one agent wait for another, and `jmux msg` hands it a message through its Stop hook instead of typing over its work.
- **Answer from anywhere.** The notifications panel (⇧⌘I) lists every agent waiting on you with Allow, Deny and a reply box, and so do `jmux allow`, `deny` and `reply`.
- **On your iPhone.** The jmux iPhone app pairs with your Mac by QR code and shows every agent, which one needs you, and each pane's output, live. Allow, deny or reply from the couch; type into any pane. See [On your iPhone](#on-your-iphone).
- **Attention rings.** Bell, OSC 9 / 99 / 777, `jmux notify` or a Claude Code hook rings the pane, lights its workspace and badges the Dock. Long commands ring when they finish.
- **Browser pane.** Click a port chip and the page opens beside your terminal. A dev server that isn't up yet loads when it is. ⌘R reloads.
- **⌘-click anything.** A localhost link opens in a browser pane, `file.swift:42` opens in your editor (`editor = code -g {file}:{line}` in the config), a folder opens in Finder.
- **Paste screenshots.** ⌘V with an image on the clipboard saves it and pastes the path, so an agent can read it. Copied files paste as paths too.
- **Review the agent's work.** ⌥⌘D (or `jmux review`) opens the uncommitted diff beside the agent. Click any line to comment, then send the comments to the agent as one message.
- **Preview files.** ⌘-click a markdown file or an image (or run `jmux preview <file>`) to open it rendered beside the shell. It refreshes whenever the file is saved. `preview = off` sends them to your editor instead.
- **A workspace per branch.** `jmux worktree feature-x` checks the branch out in its own git worktree beside the repo and opens a workspace there, grouped with the repo, so several agents can work on separate branches at once. `jmux worktree remove` cleans it up and keeps the branch.
- **A browser agents can use.** `jmux browser open <url>` opens a page in a pane; `snapshot` lists its headings and controls with refs (e1, e2…), then `click`, `fill`, `press`, `eval`, `console`, `wait` and `screenshot` act on it. An agent can check its own web app without a separate browser tool.
- **An iPhone beside the agent.** `jmux sim open` (or File → Open Simulator) shows an iOS Simulator's screen in a pane, booted headless with no Simulator window. `jmux sim run` builds the Xcode project in the folder for that device, installs and launches it, and prints a screenshot path the agent can read; a failed build prints just its errors. `jmux sim shot`, `url`, `appearance light|dark` and `statusbar clean` (9:41, full bars, for store screenshots) do the rest.
- **Hands on the iPhone.** The agent can use the app, not just look at it: `jmux sim tap 196 430` (points, or `50% 80%`), `swipe up`, `type "hello"`, `key return` and `button home`, then `jmux sim shot` to see what happened. You can too: click and drag on the pane's screen to touch it, and type while it has focus. jmux talks to the simulator through Xcode's own input channel, so it works with no Simulator window and needs no extra tools.
- **Tap it by name.** `jmux sim ui` lists what's on the screen, each element's role, label and frame, read from the app's accessibility tree. So the agent can `jmux sim tap "Sign In"`, `jmux sim fill Email "me@example.com"` and `jmux sim wait "Welcome"` instead of guessing coordinates from a screenshot. Inspect in the pane outlines every element; click one to copy the command that taps it.
- **Mac apps, too.** `jmux mac ui Notes` lists what's in an app's windows, read from the Accessibility API, and the agent can `jmux mac click Notes "New Note"`, `jmux mac fill Mail Subject "Invoice"`, `jmux mac type`, `jmux mac key cmd+s`, `jmux mac wait` and `jmux mac shot`. It works on apps in the background: nothing moves your mouse or brings the app forward, so you keep working while it does. Each action shows on the agent's pane and in `jmux mac log`. System Settings, Keychain Access, password managers and jmux itself are off limits. jmux needs Accessibility access first, and Screen Recording for pictures: `jmux mac allow` asks for both and opens the spot in System Settings.
- **Flows.** A flow is a text file of `sim`, `mac` and `browser` steps, one per line (`sim tap "Sign In"`, `sim wait Welcome`, `mac click Invoices Send`, `browser fill Email me@x.co`), and `jmux flow run signin.flow` replays it, stops at the first step that fails, says why and takes a screenshot there. A step waits up to five seconds for its element, so a sheet still sliding in doesn't break it. It exits non-zero on a failure, so it works in scripts and hooks. Make one by pressing Record in the simulator pane (your taps become steps by name, so they survive layout changes), with `jmux flow save` (the steps an agent just ran in its pane), or in any editor.
- **Visual checks.** `jmux sim match home.png` compares the simulator's screen with a saved picture. The first run saves it; later runs pass when less than half a percent changed, and otherwise write `home.diff.png` (the screen dimmed, what changed in pink) and `home.new.png` beside it. The clock and battery don't count. `--tolerance 2%` loosens it, `--update` accepts the new look, and `jmux mac match` does the same for a Mac app's window. In a flow, a match waits a few seconds for the screen to settle before it fails.
- **Web steps in flows.** `browser open`, `click`, `fill`, `press`, `wait text` and `wait selector` are flow steps too, so one flow can sign in on a web page, then check the iPhone app and a Mac app. A page next to the flow opens from there, a field is found by its label, and an agent's browser steps save with `jmux flow save` like its sim and mac steps. `jmux test` runs web flows without a simulator.
- **The flow language.** `set NAME value` and `${NAME}` (from the flow, else the environment) fill in steps; `secret PW "My App"` reads a Keychain item and never shows it, not even when a step fails on it; `include signin.flow` pulls in shared steps; `repeat 3` … `end` repeats a block; and `expect text`, `expect value` and `expect count` check a web page or the simulator's screen, waiting a few seconds for it to come true.
- **Accessibility audit.** `jmux sim audit` reads the screen's accessibility tree and a screenshot and lists controls VoiceOver can't name, tap targets under 44 by 44 points, and text without enough contrast against what's behind it (4.5:1, or 3:1 for large text). It exits 1 when it finds any, and `sim audit` is a flow step, so a device matrix run audits every setup, dark mode and large text included.
- **Video of every flow.** `jmux test --video` records the simulator while each flow runs and saves an mp4 per flow in `jmux-results/videos` (or under `--out`). `--video failed` keeps only the ones that failed, which is what you want in CI: upload the folder and watch what went wrong.
- **Device matrix.** `jmux test flows --devices "iPhone SE, iPhone 15 Pro Max, iPad" --appearance light,dark --text default,large` runs every flow on every setup, one at a time, and switches each device's appearance and text size as it goes (`jmux sim textsize large` does it by hand). It ends with a contact sheet, `jmux-results/sheet.png`, of the screen every run ended on, failures outlined in pink, and one JUnit report with a suite per setup.
- **Flows from a sentence.** `jmux flow gen "sign up and open settings"` finds its own way through the app by the names on screen: it restarts the app and tries what can be tapped, up to three taps deep for each part of the goal, filling empty fields with sample values (an email for Email, a password for Password) before leaving a screen. It knows a few other words for the same thing ("sign up" also finds Create account, Register and Get started). It never taps Delete, Remove, Sign out or Reset, or anything that buys, sends, posts or shares, unless the goal asks for it. It restarts the app between tries but keeps its data, so an app that stays signed in after the first part of a goal may need a fresh install first. It won't write over a flow that's already there. It saves the path as `flows/sign-up-and-open-settings.flow` (or `--out`), ending on something the last screen shows, then replays it once and says whether it passes.
- **Performance.** `jmux sim perf launch` restarts the app and times how long it takes to show its first screen (the median of 3 runs, or `--runs N`). `jmux sim perf memory` reads how much memory the running app uses. `--budget 2s` or `--budget 300MB` fails the command when it's over. In a flow, `perf launch < 2s` and `perf memory < 300MB` are steps that fail the flow, and so `jmux test` and your CI, when the app gets slower or heavier. `--app <bundle id>` picks the app when several of yours are running.
- **Network.** `jmux sim net` starts a small HTTP server on your Mac (http://127.0.0.1:8765, or `--port`) and opens a pane listing every request your app makes to it, with the status and how it was answered. The simulator shares your Mac's localhost, and apps jmux starts (`jmux sim run`, `jmux sim relaunch`, and the restarts in flow gen and `sim perf`) get the address as the `JMUX_API` environment variable, so a debug build can use it as its API base URL. `jmux sim mock GET /api/user user.json` answers that route from a file (or `'{"ok":true}'` in quotes, with a status after it: `jmux sim mock POST /api/login error.json 401`); a path ending in `*` covers everything under it. With `--upstream https://api.example.com`, routes with no mock go on to the real API. In a flow, `mock GET /api/user user.json` does the same, with the file next to the flow. `jmux sim mock list`, `jmux sim mock clear` and `jmux sim net stop` tidy up.
- **Logs and crashes.** `jmux sim log` opens a pane streaming the log of the apps you installed, not the system's (`jmux sim log MyApp` for one process). `jmux sim crashes` lists the simulator's app crashes from the last hour (`jmux sim crashes 10` for ten minutes) with the function, file and line they happened at and Swift's own message, like a force unwrap of nil. A flow step that fails because the app crashed says so under the failure, with the report's path.
- **App Store screenshots.** `jmux shots flows --devices "iPhone 16 Pro Max, iPad Pro 13-inch (M4)"` runs every flow on each device with a clean status bar (9:41, full bars) and keeps the screen each flow ends on, at the device's own size, which is already an App Store size. Each also gets a framed copy, the screen in a rounded bezel under a caption taken from the flow's first `#` comment, in `jmux-shots/<device>/framed/`. `--upload --app 123456789 --version 2.0` sends each device's framed set (or `--raw` for the plain ones) with [`asc`](https://github.com/rorkai/App-Store-Connect-CLI), picking the display type from the pixel size.
- **Flow repair.** When a step misses because a label changed, the failure names the closest one there ("did you mean \"Log In\"?"), on the simulator, a Mac app or a page. `jmux flow fix login.flow` puts the new label in the line and runs the flow again, until it passes or nothing close is left. Lines that use `${NAME}` or sit in an included flow are left for you.
- **Flows in CI.** `jmux test` runs every flow in `flows/` (or the folders and files you name), prints a line per flow with the failing step under a failure, and exits 1 if any failed. With no jmux running, as on a CI machine, it starts a hidden one of its own and quits it after, leaving failure screenshots in `jmux-results/`. `--junit report.xml` writes a report CI can show, and on GitHub Actions a failure becomes an annotation on the line of the flow that failed. `.github/workflows/flows.yml` is a working recipe: boot an iPhone, install the app, `jmux test`.
- **Every run is kept.** `jmux test` remembers what passed, at which commit, how long it took, and the picture or video of what didn't. `jmux runs` lists them, `jmux runs show 12` opens one up, and Window → Test Runs (⌥⌘R) shows them all. `jmux runs compare` says what broke, what's fixed and what got slower since the run before.
- **Flaky flows.** `--retries 1` gives a flow that fails another go. If it then passes, the run says so instead of hiding it. `jmux runs flaky` lists the flows that both passed and failed with nothing changed in between.
- **Only what you touched.** Put `# covers: src/login/**` at the top of a flow and `jmux test --changed` skips it when nothing there changed since the branch left main. A flow that doesn't say what it covers always runs.
- **On GitHub's Macs.** `jmux cloud setup` writes a workflow that runs the flows on pull requests, split over two Macs (`--macs 4`, `--build "./build.sh"`). `jmux test --cloud` runs this commit's flows there now and brings the results, pictures and videos back into your history. It pushes a branch of its own for that and removes it after. Changes you haven't committed stay with you unless you add `--with-changes`. The minutes count on your GitHub plan.
- **For the pull request.** `jmux runs report --pr` posts the last run as a comment. On GitHub the same write-up is the job's summary.
- **Any language.** `jmux run app.py` runs a file with the right tool for its language, picked by extension (about 50: Python, JavaScript, TypeScript, Ruby, Go, Rust, C, C++, Swift, Java, Kotlin, Haskell, Elixir, Julia and more), then by its shebang, in a pane beside you that the next run reuses. Compiled languages build to a scratch binary first. A missing tool says how to get it, and a project's jmux.json can add its own (`"runners": {".py": "uv run $file"}`). Pages open in a browser pane, Markdown and images in a preview, and a `.flow` replays. `jmux repl py 'print(6*7)'` keeps a REPL pane per language and types code into it; `jmux read` shows the answer.
- **Project commands.** Put a `jmux.json` in a repo, `{"commands": {"Dev server": "npm run dev", "Tests": "npm test"}}`, and each one is in the palette (⇧⌘P, "Run Dev server") and in `jmux run`. It opens in a pane to the right, in the project folder, named after the command.
- **Events and automations.** `jmux events` prints what happens as it happens: an agent starts working, gets blocked or goes idle, a notification, a workspace opening or closing, a shell exiting. Add `on-blocked = say "an agent needs you"` (or `on-idle`, `on-notify`, `on-exit`…) to the config to run a command on any of them.
- **Claude Code teams as splits.** With `tmux = true`, panes get a `tmux` that speaks to jmux, so tools that drive tmux panes, like Claude Code's agent teams, open their teammates as native jmux splits, named in each pane's header.
- **Shells that outlive the app.** With `detach = true`, every shell runs in a small helper (`jmuxd`), so quitting, a crash or an update leaves your agents running and jmux reattaches to them, output and all.
- **Splits that remember.** Layout, sizes, folders and recent text restore on relaunch, and Claude Code picks its session back up (`claude --resume`). Zoom any pane.
- **Type into every pane at once.** ⌥⌘I (or `jmux broadcast on`) sends what you type to every pane in the workspace, each ringed in orange while it's on. Text jmux sends for you, like `jmux send`, still goes to one pane.
- **Move panes and workspaces around.** Swap a pane with its neighbour, move it into a workspace of its own (`jmux break`) or into another one (`jmux join api`), and give a workspace its own window (Window → Move Workspace to New Window, or `jmux window`). Shells keep running through every move.
- **Agents on other machines.** `jmux ssh build-box` (or "SSH to build-box" in the palette, which lists your ssh config's hosts and the ones you've opened) opens a workspace there. jmux forwards its socket over the connection and copies its CLI across, so once you run `jmux hooks setup` on that machine, its agents show working, blocked or done in your sidebar and ring like local ones. One sign-in covers both steps.
- **Themes, light and dark.** Settings shows twelve themes as swatches (Catppuccin, Tokyo Night, GitHub, Dracula, Nord and more, plus any Ghostty theme by name). Light themes get a light window. Turn on "Match the Mac's light and dark mode" and jmux switches with the system (`theme = light:jmux Light,dark:jmux`).
- **Quick terminal.** `quick-terminal = ctrl+grave` (or the switch in Settings) drops a terminal down from the top of the screen over any app, and the same key hides it. Window → Quick Terminal and `jmux quick` work without a hotkey.
- **Stays awake for your agents.** While any agent is working, jmux keeps the Mac from idle-sleeping (the display can still sleep), and lets go when they're done. `keep-awake = false` turns it off; `jmux awake` says whether it's on.
- **Record a pane.** Window → Record Pane (or `jmux record start`) saves a pane's output as an asciicast in ~/Movies/jmux, ready for `asciinema play` or to share.
- **Side panel.** A column on the right of the main window for the TUIs you keep open: lazygit, btop, a log tail. It stays put as you switch workspaces, and ⌥⌘B shows and hides it. An item set to follow (`jmux side add lazygit --follow`, or View → Add to Side Panel…) gets one copy per workspace, started in that workspace's folder the first time you look, so it always shows the repo you're in; closing a workspace stops its copy. Several items sit as tabs. A tool that quits leaves a Start Again button rather than restarting by itself. The panel's items, width and visibility come back on the next launch.
- **Plugins.** Small scripts in `~/.config/jmux/plugins` add to each workspace's row. The file name says how often it runs (`todo.30s.sh`, `ci.2m.sh`); it runs once per workspace, in that workspace's folder, with `JMUX_WORKSPACE_NAME`, `JMUX_BRANCH` and `JMUX_CWD` set. Its first line becomes a badge (`4 todos | color=orange`); lines after `---` become actions in the row's right-click menu and the palette: `run=` a command in the background, `send=` one typed into the pane, `href=` a link. A plugin that fails says why in `jmux plugins`; one that hangs is stopped after 10 s (`plugin-timeout`). `jmux plugins new <name>` writes a starter, and [plugins/](../examples/plugins) has a CI badge and a TODO count to copy.
- **Packs.** Plugins, themes, runners and flows other people made, with one command: `jmux pack search`, then `jmux pack add web-checks`. A pack also comes from GitHub (`jmux pack add ann/tools@v1`) or a folder. Before anything is installed you see who it's from, what would run by itself and what runs only when you ask, and what you say yes to is what you get, byte for byte. `jmux pack update` fetches newer versions and says which files are different, `jmux pack back <name>` returns to the one before, and Window → Packs (⌥⌘P) does all of it with the mouse.
- **What a pack can and can't do.** Its plugins are scripts that run as you, so read them first, like any script. Its themes set colours only. Its flows (`include web-checks/sign-in URL=… PASSWORD=${PASSWORD}`) see only the values you pass them: not your Keychain, not your environment. Its runners are for kinds of files jmux has no tool for. Once a signed pack is installed, an update has to carry the same signature.
- **Make a pack.** `jmux pack new my-pack` starts a folder: `pack.json` (a name, a version, a line about it, runners), `plugins/`, `themes/` and `flows/`. `jmux pack check` says what's wrong with it, `jmux pack sign` signs it with a key made on your Mac the first time, and `jmux pack submit` writes what to send to have it listed.
- **Fleet.** Your other Macs' agents in this sidebar. On the other Mac turn on Settings → iPhone and Copy Link; paste it into Settings → Fleet here (or `jmux fleet add <link>`). Each Mac gets a header with what needs you, and a row per agent, waiting ones first; one that starts waiting rings here too. Click a row to read its screen, Allow or Deny it, or type to it. It's the same encrypted link the iPhone app uses, so another Mac can only look, answer and type. `jmux fleet` lists every agent on every Mac; `fleet-blocked` runs automations.
- **Tasks.** Point jmux at a checklist (`jmux tasks start TODO.md`, or File → Start Tasks from Checklist…) and each open `- [ ]` line gets its own git worktree, workspace and agent, three at a time (`--max`). The sidebar groups them under the file with a running count, and a finished task's row says what it changed. Merge one (right-click, the palette, or `jmux tasks merge 2`) and it lands as a merge commit with its line ticked; a conflict backs out and says which files. Discard throws a task's worktree and branch away. `--supervisor` starts one more agent that's told how to review and merge the rest with jmux's own commands. No checklist yet? `jmux tasks plan "add sign in with Apple"` (or File → Plan Tasks…) starts a planner agent that reads the repo and writes one: independent tasks, one per line. Its row says when the plan is ready; edit it if you like (right-click → Open Plan), then Start Tasks, or pass `--go` to start as soon as it's written. The planner and its tasks share a group named after the goal. `tasks-agent = claude` sets the agent; `on-task-done` and friends run as tasks move.
- **Tasks that stay on budget.** `jmux tasks start TODO.md --budget 2 --total 10` lets each task spend $2 and the whole run $10, counted as Claude Code reports it, at API prices. A task that gets there is interrupted and its row says so; `jmux tasks budget 5 --task 3` gives it more and it carries on. Agents that don't report a cost have no limit. `tasks-budget` and `tasks-total` set your usual ones.
- **Done means it passes.** `jmux tasks check "npm test"` saves a check for the repo (or pass `--check` for one run). When an agent stops, jmux runs the check in that task's worktree. If it fails, the end of the output goes back to the agent, twice (`--retries`), and only a pass makes the task ready to merge. `jmux tasks log 3` shows the last output. The check lives in git's own config, so a repo you clone can't bring one along. It may run for 15 minutes (`tasks-check-minutes`).
- **Another go.** `jmux tasks retry 3 "claude --model opus"` (or right-click → Try Again) has another agent take a task over, with the work so far and what the check said. `--fresh` throws the work away and starts again from the base. `--then "claude --model opus"` on a run does it by itself once the retries are used up: start with a cheap model and pay for a better one only where it's needed.
- **Quit whenever you like.** A run is kept with its costs and limits, and comes back with jmux. What was under way says "Interrupted" and waits: `jmux tasks resume` has the agents carry on and starts the queue again, so a relaunch never spends money by itself. With `detach = true` the agents keep going while jmux is closed.
- **In order, and by itself.** A line that starts `after 1, 2:` waits until those lines are merged, so its agent starts from their work. Numbers count every line of the checklist, ticked ones too. Add `--merge` and a task goes in as soon as its check passes; if it conflicts, its own agent merges your branch into its own and tries again, twice at most. `--merge` needs a check, and your repo has to be on the branch you started from with nothing uncommitted.
- **Races.** `jmux tasks race "fix the flaky login test" --agents "claude, codex, claude --model haiku"` gives one task to several agents side by side. Compare what they did and merge the one you like; the rest are thrown away. With `--merge`, the first one whose check passes wins.
- **Which model is worth it.** `jmux bench --agents "claude --model haiku, claude --model opus" --tests tests` takes the last five tasks jmux merged in this repo (`--last`), puts each one back to where the repo was, and gives it to every agent you name. Your check decides who passes, with the tests that landed with the task put back first. `jmux bench results` compares them: how many passed, what a task cost, how long it took. The work itself is thrown away. `jmux tasks scores` is the same table for your real tasks, with how often each agent passed the check first time.
- **The run at a glance.** Window → All Tasks (⌥⌘K) lists every task with its state, cost and changes, and buttons to merge, try again, show or discard it. Copy Report, or `jmux tasks report`, gives you the run as a Markdown table for the pull request.
- **Show someone.** Right-click a workspace → Share, or `jmux share`, copies a link that's good for that one workspace for 8 hours (`--for 2h`). They paste it into Settings → Fleet in their jmux, see the screen and can comment on it. `--control` lets them type and answer the agent too, which is as much as sitting at your keyboard. `--project` shares every workspace of the repo. The row shows how many are watching; `jmux share stop` ends it. It runs straight between the two Macs, encrypted with the key in the link, so they have to be on your network or VPN.
- **Comments.** What someone says about a shared workspace rings like any note and waits in `jmux comments`. It never goes to the agent by itself: `jmux comments give 2` hands one over, `jmux comments drop 2` forgets it. On a task's pane it's also a note on the task, as is `jmux tasks note 3 "ask Bo"`, and notes end up in the report.
- **Hand a branch over.** `jmux handoff "the button is left"` puts the branch's commits, the changes you haven't committed and your note into one file. Send it however you like. In their clone, `jmux handoff take shop-login.handoff` makes a worktree with all of it, and `--agent claude` lets an agent carry on. What git ignores, like `.env`, stays with you.
- **Two agents, one file.** When two worktrees of a repo change the same file, both rows show it and an `overlap` event goes out, so you hear about it before the merge does. `jmux overlaps` lists them.
- **A repo's own settings.** `jmux.json` in the repo can say what its tasks may spend and how they're checked: `{"tasks": {"budget": 2, "total": 10, "check": "npm test"}, "worktree": {"setup": "npm ci"}}`. The numbers apply unless your config has its own. The commands are only suggestions: `jmux trust` shows them, `jmux trust --yes` uses them.
- **Shared steps.** A flow in `flows/shared` is for other flows: `include signin USER=ada` runs `flows/shared/signin.flow` with that value. `jmux flow list` shows every flow, what it's for, and how many use the shared ones. `jmux test` leaves them out.
- **Standup.** `jmux standup` writes down what you and your agents got done since the last working day, what's under way and what waits for an answer, in Markdown. `--days 7` goes further back.
- **Session vault.** Window → Session Vault (⇧⌘J) lists every Claude Code session on this Mac, newest first, and searches what you asked and what Claude answered. Resume one in a new workspace in its own folder, fork it, or fork it from any earlier prompt: jmux writes a new session holding everything before that prompt, and Claude picks up from there. The original is only read. `jmux vault` does the same from the shell.
- **A checkup.** `jmux doctor` looks at everything jmux works with: the app and its command, your agents and their hooks, git, `gh`, Xcode and the permissions. Each line that needs fixing comes with the command that fixes it, and it exits 1 until they're done.
- **Prompts on a schedule.** `jmux schedule "every weekday 9:00" "update the dependencies and run the tests"` starts an agent with that prompt in the folder you're in, on time. Times can be `in 2h`, `18:30`, `tomorrow 9am`, `every 2h`, `every day 9:00` or `every mon,thu 9:00`. `--worktree` gives each run its own branch, and `--agent` picks the agent. The next run goes to the same agent if it's still open, and is skipped if it's still working. Schedules run while jmux is open; a run missed by more than an hour is skipped, and `jmux schedule` says so. `jmux schedule run 1` runs one now.
- **What it cost.** `jmux cost` lists what each Claude Code session cost today, biggest first, with its branch and model. `week`, `month` and `all` look further back, and `--by project` or `--by day` adds them up; worktrees count under their repo. The numbers are Claude Code's own, at API prices, and jmux keeps them on this Mac after a session ends. On a Claude plan you don't pay them: they show which work is expensive. It needs `jmux statusline`, which `jmux hooks setup` adds.
- **Claude plan meter.** The foot of the sidebar shows how much of your Claude plan's 5-hour and weekly limits is used, and which workspaces used it: jmux splits each rise in the 5-hour meter by what each workspace's agents spent. `jmux hooks setup` routes Claude Code's status line through `jmux statusline`, which feeds the meter and then runs your own status line, so what you see doesn't change. Codex's limits show under Claude's, with nothing to set up: jmux reads them from the session files Codex keeps in `~/.codex`. Only Claude prompts are held.
- **Held near the limit.** Past 95% (`usage-hold = 90`, or Settings), a new prompt to any agent is held: Claude Code shows why, the workspace says "Held until the reset", and jmux types it in by itself when the plan resets. Send it again to go now. Messages between agents wait too, and `on-limit` and `on-reset` automations run as it crosses.
- **Issue to release.** `jmux ship 12` takes a GitHub issue all the way. An agent reads it and writes a plan. It writes a flow that does what the issue describes, and jmux runs that flow to see it fail. The agent fixes the cause, and jmux runs the same flow again, your own check and every other flow. Then come the pull request, GitHub's checks, the merge and your release command. `jmux ship` shows where each one is, and so does Window → Ship (⌥⌘S).
- **Three times, it waits for you.** For the plan, for the diff, and for the release. Say yes with `jmux ship yes 12`, with the button in the window, or on your iPhone, or send it back with what should be different: `jmux ship back 12 "keep the old total"`. A yes is for the exact commit you saw: anything that changes after it goes through the proofs again, and back to you. An agent's own pane can't say yes. That stops one that says it by mistake, not one that sets out to get around it, since it runs as you.
- **What jmux checks itself.** The flow has to fail before the fix, for a reason you get to read, and it has to pass after it without having been changed. A fix that touches no code doesn't count. When a proof fails, the agent hears what went wrong and tries again, three times, and then it's yours. When GitHub cuts a run off, you hear about it and the agent doesn't.
- **Set it up for a repo.** `jmux ship set` with `build` (before the flows), `check` (your tests), `devices` ("iPhone 16, iPhone SE"), `shots` (new App Store pictures) and `release` (what to run on a clean checkout of the merge). A repo can suggest them in `jmux.json` under `"ship"`, and nothing from there runs until you say `jmux trust --yes`.
notify-after = 30            # a command that runs this many seconds rings when it ends (default 15)
- **GPU rendering.** `renderer = metal` (or the switch in Settings) draws panes on the GPU with SwiftTerm's Metal renderer. It's off by default for now; CoreText stays the default.
- **Nothing drawn that you can't see.** A window covered by others or minimized stops drawing until it shows again, and panes in other workspaces, hidden tabs or behind a zoomed pane are never drawn at all. Their shells keep running.
- **Kitty keyboard and graphics.** Apps can turn on the kitty keyboard protocol, so Shift+Return, Ctrl+I and Escape reach them as distinct keys, and show images inline with the kitty graphics protocol.
- **Review a whole branch.** `jmux review --branch` (⇧⌥⌘D) shows everything since the branch left main, uncommitted work included, with the same line comments for the agent; name another base with `--branch develop`. `jmux review --staged` shows only what is staged.
- **Open, weigh and close from the shell.** `jmux .` or `jmux ~/code/api` opens a folder as a workspace and starts jmux when it is not running. `jmux top` lists the processor and memory each workspace uses and its biggest process. `jmux close` closes a pane and `jmux close --workspace api` a workspace; both refuse while an agent there is busy unless you add `--force`.
- **Undo a turn.** When you send Claude Code a prompt, jmux takes a picture of the repo first. `jmux undo` puts the files back as they were before the last turn, `jmux undo 3` before turn 3, and `jmux turns` lists them with their prompts. The files as they are now are saved first, so running `jmux undo` again brings them back. `jmux review --last-turn` (⌃⌥⌘D) shows only what the last turn changed. Pictures are git commits outside your branches; HEAD, the index and ignored files are never touched. The last 30 per pane are kept; `checkpoints = false` turns it off. A home folder that is itself a git repo is never pictured, and a turn whose picture takes longer than 20 seconds goes without one: `jmux undo` says so rather than undoing the turn before it.
- **Hibernate idle agents.** An agent waiting for you still holds its memory. `jmux hibernate` (⌃⌥⌘H) quits an idle one and marks its pane Asleep; `jmux wake`, or the same keys, brings it back with its session. `hibernate-after = 30` in the config does it by itself after 30 idle minutes in a workspace you are not looking at. It needs to know how to resume the agent: `jmux hooks setup` covers Claude Code, and `jmux resume "<command>"` covers others.
- **More agents in the sidebar.** `jmux hooks setup` now covers Gemini CLI, which reports working, idle and needs you. Agents without hooks, such as OpenCode, Aider and Amp, show working while they print and idle once they go quiet; jmux cannot tell when one of those is asking you something. `detect-agents = opencode, my-agent` in the config sets the list, `detect-agents = false` turns it off.
- **Browse files.** `jmux files`, or ⌥⌘O, opens the folder in a pane: folders first, git state beside each name, and a filter at the top. Click a folder to go in, or a file to preview it.
- **How long, and on what.** The sidebar shows how long an agent has been working, idle or waiting on you. `jmux agents` lists every agent with its last event, the ones that need you first and the longest wait on top. `jmux list --json` has the same as `agentSeconds` and `event`.
- **Worktrees that start ready.** A new worktree gets a copy of the repo's `node_modules`. The copies share disk space until a file changes, and each agent can change its own without touching the rest. `worktree-copy = node_modules, .env` adds other files git ignores; `worktree-copy = off` turns it off. `jmux worktree setup "uv sync"` sets a command each new worktree of that repo runs first, before its agent starts, for virtual environments and anything else that can't be copied. To share one Python environment between them instead, run `jmux worktree setup 'export UV_PROJECT_ENVIRONMENT=$HOME/.venvs/myrepo; uv sync'`: the agent gets the variable too, but panes you open later don't. It stays in your own git config, so it never comes with a repo you clone. Thanks to u/partrita on Reddit, who asked about reusing a venv.
- **Worktrees that clean up.** Merging or discarding a task removes its worktree. For branches you merged yourself, `jmux worktree clean` removes the worktrees, squash-merged pull requests included (that part needs `gh`), and closes their workspaces. It keeps the branch, and keeps any worktree with uncommitted changes or something still running. Files git ignores go with the folder. `jmux worktree clean -n` only lists them. Thanks to u/dawedev on r/SideProject, who asked where the old ones go.
- **From issue to agent.** `jmux issue 12` makes a branch and worktree named after the GitHub issue and starts an agent that reads it, fixes it and commits. It does not push. `jmux issues` lists the open ones. It needs the `gh` command, and `tasks-agent` or `--agent` picks the agent.
- **Wait for words.** `jmux wait api --text "ready on"` returns when that text shows up in a pane, and prints the line. An agent can start a server in one pane and carry on the moment it is up. `--timeout` gives up.
- **Saved layouts.** `jmux layout save web` keeps a workspace's splits, sizes, tabs, folders and web pages. `jmux layout open web ~/code/shop` opens the same shape over another folder. They are JSON files in `~/.config/jmux/layouts`.
- **A switch that's on but not counting.** If System Settings shows jmux switched on and macOS still refuses it, remove jmux from that list with the minus button and run `jmux mac allow` again.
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

## Do you need more than one agent?

Often you don't. One agent on one problem, with you reading along, is a good way to work, and jmux is a fine terminal for it. More than one helps when the work splits into parts that don't touch each other, or when one agent spends its time waiting on a build or a test run:

- A bug in one project while another updates its dependencies.
- The same checklist of small fixes, each on its own branch, so you review instead of wait.
- One agent writing the change, and a second one reading it with fresh eyes.

It doesn't help when the tasks overlap, because you spend the saved time merging. Start with two.

## On your iPhone

The iPhone app isn't on the App Store yet. Install it from this repo: open `ios/jmux-ios.xcodeproj` in Xcode 15 or later, pick your iPhone and press Run (iOS 16+).

1. In jmux, open Settings (⌘,) and turn on **Allow the iPhone app** (or put `remote = true` in the config).
2. Open the jmux iPhone app and scan the code Settings shows, or copy the link to your phone and tap Paste Link.

The phone finds your Mac by name on the local network, and uses the address in the code elsewhere (Tailscale, a VPN). The link is TLS with the code's 32-byte key as a pre-shared key, so a phone without the code can't connect at all. A paired phone can list workspaces, read panes, answer blocked agents, send messages and type; it can't quit jmux, change settings or run the other socket commands. **New Code** in Settings unpairs every phone at once.

**Alerts (not live yet).** This is built and tested, and starts working once the relay has its key from Apple. Turn on Alerts in the phone app (the ••• menu, or the card it shows once) and the phone buzzes when an agent has been waiting on you for 8 seconds and you aren't looking at its pane. Allow, Deny and Reply work from the lock screen while the phone can reach your Mac: the same network, Tailscale or a VPN. An answer only counts for the question it was shown with, so a late Allow never approves something newer.

Alerts are the one thing here that leaves your network, because only Apple can wake an iPhone. Your Mac seals the text with a key made from the pairing code, sends it to a small relay at jmux.jaybulb.com (`site/push.js`), which hands it to Apple, and your phone opens it. The relay and Apple see that an alert was sent, your phone's push token and a random pane id, and can't read the question. The relay stores nothing. Alerts are off until a phone asks for them. `phone-alert-after` sets the wait in seconds, and `phone-alert-relay` points at a relay of your own, for an app you signed yourself.

## Use

```sh
jmux new ~/code/api api --cmd "npm run dev"   # workspace that runs a command
jmux ssh build-box                            # workspace on another machine; its agents report here too
jmux hosts                                    # your ssh config's hosts plus the ones you've opened
jmux split down
jmux browse 3000                              # open localhost:3000 in a browser pane
jmux send 'npm test\n'                        # type into the focused pane
jmux notify "Build" "Tests passed"            # ring this pane
jmux agents                                   # every agent: state, for how long, and its last event
jmux agent working                            # mark this pane's agent: working, blocked, idle or off
jmux wait 2 && jmux send 'review it\n'        # wait until workspace 2's agent stops working, then act
jmux wait api --text 'ready on' && jmux browse 3000   # wait until a pane prints something
jmux layout save web; jmux layout open web ~/code/shop   # the same splits over another folder
jmux read 2 --lines 40                        # what workspace 2's agent last printed
jmux status "running migrations"; jmux progress 40%   # a line and a bar in the sidebar
jmux list --json                              # workspaces, panes, agents and status for scripts
jmux msg 2 "tests pass on my side, rebase"   # message workspace 2's agent: typed now if idle, else at its next stop
jmux waiting; jmux allow 2; jmux deny 2; jmux reply 2 "use the staging db"   # answer blocked agents (a reply to Claude's permission menu is "no, do this instead")
jmux review                                   # the uncommitted diff beside the agent, with line comments
jmux preview README.md                        # markdown, images or any text file, refreshed on save
jmux issue 12                                # a worktree with an agent on that GitHub issue (jmux issues lists them)
jmux worktree feature-x --cmd claude          # a workspace on its own git worktree (jmux worktree remove)
jmux worktree setup "uv sync"                # what each new worktree of this repo runs first
jmux worktree clean                          # remove the worktrees whose branch is merged (-n only lists them)
jmux pin; jmux color teal; jmux group api     # keep it on top, colour its badge, group it
jmux unpin; jmux colour none                   # and undo it (color and colour both work)
jmux select 2; jmux rename "auth refactor"    # switch to workspace 2; rename the current one
jmux jump                                     # go to the newest unread ring
jmux clear                                    # mark every ring and note read
jmux log "migrated 3 tables"                  # a quiet note on this pane, no ring
jmux inbox                                    # messages waiting for this pane's agent (from jmux msg)
jmux ls; jmux open 3000                       # short for jmux list and jmux browse
jmux renderer                                 # which renderer this pane draws with: metal or coretext
jmux ping                                     # pong when jmux is running
jmux browser open localhost:3000              # then: snapshot, click e3, fill e4 "hi", eval, console, screenshot
jmux sim run                                  # build this Xcode project, launch it in the simulator pane, print a screenshot path
jmux sim tap 50% 80%; jmux sim type "hi"       # touch and type in the simulator; also swipe up, key return, button home
jmux sim ui; jmux sim tap "Sign In"           # what's on screen; tap, fill or wait for an element by its label
jmux mac ui Notes; jmux mac click Notes "New Note"   # a Mac app's windows by name; also fill, type, key, menu, wait, shot
jmux flow run signin.flow; jmux flow save signin.flow   # replay sim, mac and browser steps and check them; save the ones this pane ran
jmux sim match home.png --tolerance 1%   # compare the screen with a saved picture; a diff picture when it changed
jmux test flows/ --video failed       # an mp4 of each simulator flow that fails
jmux test flows/ --junit report.xml   # every flow, a line each; exits 1 on a failure; a hidden jmux when none is running (CI)
jmux run main.go; jmux repl py 'print(6*7)'   # any file with its language's tool, in a pane beside you; a REPL pane per language
jmux resume                                   # print how this pane's agent comes back after a relaunch
jmux run; jmux run tests                      # list the project's jmux.json commands; run one in a pane to the right
jmux events | grep blocked                    # follow events: seq, type, workspace, pane, detail (tab-separated)
jmux broadcast on                             # type into every pane of this workspace (off to stop)
jmux swap; jmux break; jmux join api          # trade places with the next pane; own workspace; into "api"
jmux window; jmux window main                 # this workspace in its own window; back again
jmux pack search; jmux pack add web-checks    # plugins, themes, runners and flows from the catalog
jmux theme "Tokyo Night"; jmux quick          # switch theme; show or hide the quick terminal
jmux record start demo.cast; jmux record stop # record this pane as an asciicast
jmux side add lazygit --follow; jmux side add btop   # TUIs on the right; ⌥⌘B shows and hides them
cp examples/plugins/ci.2m.sh ~/.config/jmux/plugins/    # a CI badge on every repo's row; jmux plugins lists what's installed
jmux fleet add "jmux://pair?…"; jmux fleet     # another Mac's agents in this sidebar; all of them, listed
jmux fleet decide "M4 mini" allow <pane>       # answer one from here
jmux tasks plan "add sign in with Apple"      # a planner writes the checklist; jmux tasks go runs it
jmux tasks start TODO.md --max 2 --supervisor # an agent per open "- [ ]" line, each in a worktree
jmux tasks start TODO.md --check "npm test" --budget 2 --then "claude --model opus"   # done means it passes
jmux tasks; jmux tasks merge 1                # how they're doing; merge a done one (ticks its line)
jmux vault search flaky login; jmux vault show 3f7514f8   # find a past session; its prompts, numbered
jmux vault open 3f7514f8 4                    # fork it from prompt 4 into a new workspace
jmux schedule "every weekday 9:00" "update the dependencies" --worktree   # an agent, on time (jmux schedule lists them)
jmux cost week --by project                   # what Claude sessions cost, at API prices
jmux usage; jmux usage workspaces             # Claude's and Codex's plan meters; who used this 5-hour window
jmux usage hold 90; jmux usage release        # where prompts start waiting; send held ones now
```

Wire up Claude Code and Codex in one step: `jmux hooks setup`, or Settings → Agents → Set Up. It adds the hooks below to `~/.claude/settings.json` and a `notify` line to `~/.codex/config.toml`, keeps your other hooks, and saves the old file as `.jmux-backup`. `jmux hooks remove` takes them out again. By hand:

```json
"hooks": {
  "UserPromptSubmit": [{ "hooks": [{ "type": "command", "command": "$HOME/.local/bin/jmux claude-hook || true" }] }],
  "PostToolUse":      [{ "hooks": [{ "type": "command", "command": "$HOME/.local/bin/jmux claude-hook || true" }] }],
  "Notification":     [{ "hooks": [{ "type": "command", "command": "$HOME/.local/bin/jmux claude-hook || true" }] }],
  "Stop":             [{ "hooks": [{ "type": "command", "command": "$HOME/.local/bin/jmux claude-hook || true" }] }],
  "SessionEnd":       [{ "hooks": [{ "type": "command", "command": "$HOME/.local/bin/jmux claude-hook || true" }] }]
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
| ⌥⌘I | Broadcast input to every pane in the workspace |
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
remote = true                # let the jmux iPhone app connect (remote-port = 7377 by default)
phone-alert-after = 8        # seconds an agent waits on you before a phone with alerts on buzzes
editor = code -g {file}:{line}   # what ⌘-clicking file:line opens
preview = off                # ⌘-clicked markdown and images go to the editor instead of a preview pane
allow-keys = 1               # what Allow types at a blocked agent (deny-keys = \e)
worktree-copy = node_modules, .env   # ignored files a new worktree starts with (default: node_modules; off for none)
worktree-dir = ~/worktrees   # where jmux worktree puts checkouts (default: <repo>-worktrees beside the repo)
resume-agents = false        # don't resume agents after a relaunch
restore-scrollback = false   # don't bring back each pane's recent text
auto-name-command = claude -p --model haiku "Title this task in 2 to 5 words"   # prompt on stdin; default is a quick local guess
auto-name = off              # keep folder names
on-blocked = say "an agent needs you"   # run on an event: on-working, on-blocked, on-idle, on-off, on-notify,
                                        # on-workspace-new, on-workspace-close, on-exit, on-run. The command gets
                                        # JMUX_EVENT, JMUX_WORKSPACE, JMUX_PANE_ID and JMUX_DETAIL
theme = Catppuccin Mocha     # any Ghostty theme; twelve ship with jmux (see Settings)
theme = light:jmux Light,dark:jmux   # follow the Mac's light and dark mode
quick-terminal = ctrl+grave  # a hotkey that drops a terminal down over any app
keep-awake = false           # let the Mac sleep even while agents work
renderer = metal             # draw panes on the GPU
usage-hold = 90              # hold new prompts at 90% of the plan (default 95; off never holds)
tasks-agent = claude --permission-mode acceptEdits   # what each task runs, with the task as its last argument
tasks-budget = 2             # dollars one task may spend before it stops and asks (tasks-total for the run)
tasks-then = claude --model opus   # who gets a task whose check keeps failing
usage-file = ~/.claude/usage.json  # or read the plan meter from a file your own status line saves
codex-home = ~/work/codex          # where Codex lives, if your shell profile sets CODEX_HOME
font-family = Maple Mono NF  # a Nerd Font, for powerline prompts like starship
font-size = 14
```

## Develop

```sh
./build.sh            # build build/jmux.app (jmux, the jmuxd helper and the tmux stand-in)
./qa.sh               # headless checks on a private socket, prints PASS/FAIL and screenshots (also runs in CI)
scripts/shots.sh out  # the landing page screenshots, staged in an off-screen jmux
```

The iPhone app is in `ios/` (SwiftUI, iOS 16+, `xcodegen` spec):

```sh
cd ios && xcodegen generate && xcodebuild -scheme jmux -destination 'generic/platform=iOS Simulator' -derivedDataPath ../build/ios-dd CODE_SIGNING_ALLOWED=NO build
ios/qa.sh out         # pairs it on a booted simulator with an off-screen jmux; PASS/FAIL plus screenshots of every screen
```

`jmux hooks setup` also wires Codex: its `notify` runs `jmux codex-hook`, which reports each finished turn.

zsh (a `ZDOTDIR` shim), bash (an `--init-file` that loads your profile first) and fish (a `vendor_conf.d` file) report the folder and the running command. Your dotfiles are untouched.

Next up is in the [roadmap](roadmap.md).
