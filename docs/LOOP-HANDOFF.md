# jmux loop handoff (2026-12-01, night)

## What the loop is

Claude works the roadmap toward v5 one step at a time: each feature is a minor version (4.2.0, 4.3.0), and the polish, DMG and Homebrew cask work lands as 5.0.0. Each step gets its own pull request, a passing `qa.sh` run, and a note in `roadmap.md`. The loop stops when Joshua says so or when the roadmap has nothing left that a script can prove. The goals are in `roadmap.md`, under Releases to v5.

## Where things stand

- Main is on 4.1.0 (GitHub release v4.1.0 with jmux.zip, installed locally). It has Rename Tab on Shift-Cmd-T, Cmd-Backspace clearing to the start of the line, Cmd-B toggling the sidebar again, Apache 2.0 licensing, and a README that no longer links the website.
- QA script `qa.sh` passes 25 checks, 0 fail, including a new check for Cmd-B.
- The last CI failures were GitHub macOS runner capacity (jobs never got a runner) plus concurrency cancellations. The code was fine.
- 4.2.0 (agent state per pane: working, blocked, idle) has not started.
- The loop was stopped at Joshua's request. Nothing is half-merged.

## Next, in order

1. 4.2.0: agent state per pane, working, blocked or idle, instead of only "rang".
2. 4.3.0: `jmux wait <pane>`, so one agent can wait until another pane is blocked.
3. 5.0.0: polish pass, DMG, Homebrew cask.

## Restart prompt

```
/loop to v5? ultrathink
```
