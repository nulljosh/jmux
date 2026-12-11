# jmux loop handoff (2026-12-01, night)

## What the loop is

Claude works the roadmap toward v5 one step at a time: each feature is a minor version (4.2.0, 4.3.0), and the polish, DMG and Homebrew cask work lands as 5.0.0. Each step gets its own pull request, a passing `qa.sh` run, and a note in `roadmap.md`. The loop stops when Joshua says so or when the roadmap has nothing left that a script can prove. The goals are in `roadmap.md`, under Releases to v5.

## Where things stand (2026-12-10)

- The loop restarted 2026-12-10 toward v10 (roadmap.md, "Releases to v10"). Each release goes to main with a tag; the Release workflow builds the zip.
- 4.5.0 shipped read, status, progress, log, list --json; a blocked agent outranks unread notes. 4.6.0 shipped jmux msg and inbox (Stop hook hands queued messages over). 4.7.0 shipped jmux hooks setup (Claude + Codex) and Settings → Agents. 4.8.0 shipped pane keys, close guard, ⌘Z reopen; shifted menu keys are now capitals (⇧⌘W was hitting ⌘W). 4.9.0 shipped image paste, ⌘-click links, OSC 9;4 progress. 4.10.0 shipped prompt marks (⌘↑/⌘↓), ⌘K. 4.11.0 shipped bash integration, the SIGINT fix, and required CI QA. 5.0.0 shipped DMG, cask, keybinds, menu-built palette. 5.1.0 shipped agent resume + scrollback restore; QA unsets JMUX_PANE_ID (runs inside jmux). 5.2.0 shipped auto-names. 5.3.0 shipped the decisions panel. 6.0.0 shipped jmuxd detach/reattach (opt-in, detach = true). 6.1.0 shipped ⌥⌘F search. 6.2.0 shipped pins, colours, groups. 6.3.0 shipped worktree workspaces. 7.0.0 shipped the ⌥⌘D review pane. 7.1.0 shipped the preview pane. 7.2.0 shipped the tmux stand-in (tmux = true). 8.0.0 shipped jmux browser automation. 8.1.0 shipped jmux for iPhone (ios/, TLS-PSK remote link, Settings QR; ios/qa.sh runs it on the iPhone 15 Pro simulator, which is slow here: cold launch takes about a minute, and a wedged CoreSimulator needs its orphaned simruntime processes killed). 8.2.0 shipped `jmux events` (a long-poll over the socket), `on-<event>` automations and `jmux.json` project commands in the palette and `jmux run`. 8.3.0 shipped broadcast input (⌥⌘I), swap/break/join panes and workspaces in their own windows (Panes.swift). 9.0.0 shipped `jmux ssh` with a forwarded socket and the CLI copied to the host (SSH.swift; QA uses a fake ssh), and saved hosts in the palette and `jmux hosts`. 9.1.0 shipped twelve bundled themes with a Settings gallery, light windows for light themes, `theme = light:A,dark:B`, and a quick terminal on a Carbon hotkey (QuickTerminal.swift). QA forces JMUX_APPEARANCE=dark. 9.2.0 shipped keep-awake (an IOPM assertion while any agent works) and asciicast recording (Record.swift). 10.0.0 shipped the opt-in Metal renderer (build.sh now bundles SwiftTerm_SwiftTerm.bundle, which holds its shaders), covered windows stop drawing (Render.swift), and QA proof of kitty keyboard and graphics. The roadmap to v10 is done. 11.0.0 shipped the Claude plan meter (Usage.swift): `jmux statusline` wraps the user's own status line and reports rate_limits plus session cost; rises in the 5-hour meter are split between workspaces by cost; the UserPromptSubmit hook gets a block reply past `usage-hold` (default 95), and held prompts are typed back in after the reset.
- The loop stops at 90% of the 5-hour or 7-day plan usage (`~/.claude/usage.json`), then runs /save.
- QA's port check uses a per-run port now; something else on the iMac holds 8765.

## Restart prompt

```
/loop work the jmux roadmap toward v10, stop at 90% usage then /save
```
