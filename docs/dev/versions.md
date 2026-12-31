# Every version of jmux

Versions 11.0 to 100.1 were numbered one major per feature. From 10.1.0 the numbering is semver again: the numbers below 10.1.0 in this list are history, not the current line.

What each release added, in plain words, oldest first. The git log has the details; `docs/roadmap.md` has what comes next.

The first commit was on 29 November 2026, when jmux was still called vmux.

## A good terminal (0.3 to 4.2, 29 November to 10 December)

| Version | Day | What it added |
|---|---|---|
| 0.3 | 29 Nov | Buttons in the title bar: sidebar, notifications, new workspace |
| 0.4 | 29 Nov | A clear selected row, and a status line under each workspace |
| 0.5 | 29 Nov | A star on the branch when there are uncommitted changes |
| 0.6 | 29 Nov | A header on each split pane: what's running, with split and close buttons |
| 0.7 | 29 Nov | The command palette |
| 0.8 | 29 Nov | Workspaces that start by running a command, or by connecting to another machine |
| 0.9 | 29 Nov | The pull request's number and state beside the branch |
| 1.0 | 29 Nov | The first full list of gaps, closed |
| 2.0 | 30 Nov | A look of its own, and Download for Mac |
| 3.0 | 30 Nov | Tabs inside a pane, and a Settings window |
| 4.0 | 30 Nov | A browser pane beside the terminal |
| 4.1 | 1 Dec | Tabs you can rename, and the Apache 2.0 license |
| 4.2 | 10 Dec | Faster workspace renaming |

## It knows about agents (4.3 to 5.3, 10 December)

| Version | What it added |
|---|---|
| 4.3 | Each pane shows whether its agent is working, done or needs you |
| 4.4 | One agent can wait for another: `jmux wait` |
| 4.5 | Read any pane from a script; status and progress in the sidebar |
| 4.6 | Agents can message each other |
| 4.7 | One command connects Claude Code and Codex: `jmux hooks setup` |
| 4.8 | Keys to move between and resize panes; a busy agent takes two presses to close |
| 4.9 | Paste an image as a file, and click a file name to open it at the line |
| 4.10 | Jump between prompts and agent turns |
| 4.11 | Everything works in bash too |
| 5.0 | A disk image and a Homebrew cask; your own key bindings |
| 5.1 | Agents pick their session back up after a restart |
| 5.2 | Workspaces name themselves from the first prompt |
| 5.3 | Allow, deny or reply to an agent without going to its pane |

## It keeps running (6.0 to 10.0, 10 December)

| Version | What it added |
|---|---|
| 6.0 | Shells outlive the app, through a quit, a crash or an update |
| 6.1 | Search the text of every pane |
| 6.2 | Pins, colours and groups for workspaces |
| 6.3 | A workspace per branch, on its own git worktree |
| 7.0 | Review the changes and send comments on lines to the agent |
| 7.1 | Previews of Markdown, images and text |
| 7.2 | Claude Code's teammates open as splits |
| 8.0 | Agents can use the browser pane |
| 8.1 | The iPhone app: see every agent and answer it |
| 8.2 | Your own commands run when something happens |
| 8.3 | Type into several panes at once; more than one window |
| 9.0 | Agents on other machines report here over ssh |
| 9.1 | Themes, automatic light and dark, and a terminal on a hotkey |
| 9.2 | The Mac stays awake while agents work; record a pane |
| 10.0 | Drawn by the graphics chip, and nothing drawn that you can't see |

## A crew of agents (11 to 17, 11 and 12 December)

| Version | What it added |
|---|---|
| 11 | The Claude plan meter, with prompts held near the limit and sent after the reset |
| 12 | Search every past Claude session, then resume it or branch off |
| 13 | A checklist becomes a crew: an agent per line, each on its own branch |
| 14 | Your other Macs' agents in the same sidebar |
| 15 | Plugins: badges and actions from your own scripts |
| 16 | A side panel that stays across workspaces |
| 17 | An agent writes the checklist from a goal |

## Agents that use what they build (18 to 35, 12 and 13 December)

| Version | What it added |
|---|---|
| 18 | An iPhone simulator beside the agent |
| 19 | Tap, swipe and type in it |
| 20 | Tap things by their name instead of by position |
| 21 | The same for Mac apps |
| 22 | Flows: steps saved in a text file and played back |
| 23 | Compare a screen with a saved picture |
| 24 | Flows run in CI |
| 25 | Run a file in about 50 languages |
| 26 | Flows cover web pages too |
| 27 | Variables, secrets and loops in flows |
| 28 | A flow that breaks on a renamed button repairs itself |
| 29 | One flow on every device, in light, dark and large text |
| 30 | An accessibility check, as a step |
| 31 | App Store screenshots from flows |
| 32 | The app's log, and crashes with the line that caused them |
| 33 | Watch the app's network requests, or answer them from files |
| 34 | Speed and memory budgets that fail the build |
| 35 | Write a flow by describing it |

## Every day (36 to 50, 13 December on)

| Version | What it added |
|---|---|
| 36 | `jmux .` opens a folder; review a whole branch; see what uses the processor |
| 37 | Undo everything an agent did in its last turn |
| 38 | Put an idle agent to sleep to free its memory |
| 39 | Gemini CLI, and agents that don't report anything themselves |
| 40 | A files pane |
| 41 | How long each agent has waited, longest first |
| 42 | New worktrees start with `node_modules` |
| 43 | `jmux issue 12` puts an agent on a GitHub issue |
| 44 | Wait until some words show up in a pane |
| 45 | Saved layouts, and `jmux worktree clean` for branches that have merged |
| 46 | A setup command for new worktrees; replies reach Claude's permission questions |
| 47 | `jmux cost`: what each session cost |
| 48 | Prompts on a schedule |
| 49 | `jmux doctor`, and a hello on the first launch |
| 50 | Video of every simulator flow |

## Agents you can leave alone (51 on, 16 December on)

| Version | What it added |
|---|---|
| 51 | A spending limit for each task, and for the whole run |
| 52 | A task is done when your tests pass; failures go back to the agent |
| 53 | Hand a stuck task to another model, by hand or by itself |
| 54 | A run of tasks survives quitting jmux, and waits for you before it spends more |
| 55 | Tasks in order, merged by themselves once their check passes |
| 56 | Races: one task for several agents, keep the best |
| 57 | `jmux bench`: finished tasks done again by other models, to compare them |
| 58 | Scores for each agent: merged, right first time, cost and time |
| 59 | A report of a run for the pull request |
| 60 | A window with every task and its buttons; looking at a repo no longer locks it |

## Working with other people (61 on, 16 December on)

| Version | What it added |
|---|---|
| 61 | Share one workspace with a link, for someone to watch |
| 62 | Let them type in it and answer the agent, if you say so |
| 63 | Comments on a shared workspace, which wait for you and never reach the agent by themselves |
| 64 | Hand over a branch as one file: commits, uncommitted changes and a note |
| 65 | A warning when two worktrees change the same file |
| 66 | Task limits in the repo's `jmux.json`, and `jmux trust` for the commands it suggests |
| 67 | Shared flows with values, and a list of every flow |
| 68 | Notes on tasks, which end up in the report |
| 69 | `jmux standup`: done, under way and waiting, in Markdown |
| 70 | Share a whole project at once |

## Test runs, here and on GitHub's Macs (71 on, 16 December on)

| Version | What it added |
|---|---|
| 71 | A history of every test run, with pictures and videos |
| 72 | Another go for a flow that fails, and a list of the flaky ones |
| 73 | Run only the flows your changes touch |
| 74 | Split a run over several Macs |
| 75 | `jmux cloud setup` writes the GitHub workflow |
| 76 | `jmux test --cloud`: this commit's flows on GitHub's Macs |
| 77 | Their results and videos come back into the history |
| 78 | Compare two runs: broke, fixed, slower |
| 79 | A window with every run |
| 80 | The write-up as a pull request comment and job summary |

## Packs and the catalog (81 on, 16 December on)

| Version | What it added |
|---|---|
| 81 | Packs: a folder of plugins, themes, runners and flows that installs as one |
| 82 | Packs from GitHub, at a tag if you like |
| 83 | What a pack would run, shown before anything is installed |
| 84 | Themes from packs, colours only |
| 85 | Runners from packs, for files jmux had no tool for |
| 86 | Flows from packs, which see only the values you give them |
| 87 | Signatures: an update has to come from the same author |
| 88 | The catalog, with five packs to start |
| 89 | Updates that say what changed, and the way back |
| 90 | The Packs window, and everything to make one of your own |

## Issue to release (91 on, 16 December on)

| Version | What it added |
|---|---|
| 91 | `jmux ship 12`: an agent reads the issue and writes a plan, and waits for your yes |
| 92 | A flow that shows the problem, which jmux has to see fail |
| 93 | The fix, which the same flow has to pass, untouched |
| 94 | Your own check, and every flow on every device you name |
| 95 | New App Store screenshots along the way |
| 96 | The diff and its proof, for your second yes |
| 97 | The pull request, written from the plan and the proof |
| 98 | GitHub's checks watched, and what fails there sent back to the agent |
| 99 | The merge, and your release command on exactly what was merged |
| 100 | The Ship window: the whole way, in seven steps, and the book about jmux |
| 100.1 | Codex's limits in the plan meter, under Claude's; a home folder that is a git repo is never pictured |

## Back to honest numbers

| Version | What it added |
|---|---|
| 10.1 | A new icon; saved files that will not decode are kept; tighter security for ssh hosts, previews and updates |
| 10.2 | Settings in five tabs; ⇧⌘R renames from a small prompt when the sidebar is hidden; colours show on the selected workspace, and the menus tick the current choice |
| 10.3 | Four sidebar widths (⌥⌘= and ⌥⌘-) and its edge drags again; closed workspaces free their memory; plugins that leave something running no longer stall; lighter port scan; the side panel keeps its width |
