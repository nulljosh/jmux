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
| 8 | Agent state per pane: working, blocked, idle (not just "rang") | herdr | M | 4.2.0 | todo |
| 9 | Wait until another pane is blocked: `jmux wait <pane>`, so agents can coordinate | herdr | S | 4.3.0 | todo |
| 10 | Detach and reattach: panes keep running when the window closes | herdr | L | later | — |
| 11 | Saved ssh machines in one combined list | herdr, Termius | M | later | — |
| — | In-app browser pane (port chips open in it) | cmux | L | 4.0.0 | done |

Skipped on purpose: SFTP / vaults / cloud sync (Termius), AI autocomplete (Termius), Vision Pro (Prompt).

## Releases to v5 (updated 2026-11-30)

| Version | What | Status |
|---|---|---|
| 2.0.0 | Brand kit + design system (site/brand, tokens.css, BRAND.md); Download for Mac (GitHub release zip) | done |
| 3.0.0 | Tabs inside a pane; Settings window (⌘,) | done |
| 4.0.0 | Browser pane; port chips open in it | done |
| 4.1.0 | Rename tab (⇧⌘T), ⌘⌫ clears the line, ⌘B fixed, Apache 2.0 | done |
| 4.2.0 | Agent state per pane: working, blocked, idle | todo |
| 4.3.0 | `jmux wait <pane>` | todo |
| 5.0.0 | Polish pass, DMG, Homebrew cask | todo |

## Ingested 2026-12-07
- [ ] GitHub tests failing. Improve CI/CD.
