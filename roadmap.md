# vmux roadmap

## Gap matrix (2026-11-29)

Compared against cmux (direct rival, macOS 14+), Termius, Prompt 3, Core Shell and Secure ShellFish (Mac App Store).
Ordered by what you touch every day first, polish before novelty. One row per minor version.

| # | Gap | Who has it | Size | Version | Status |
|---|-----|-----------|------|---------|--------|
| 1 | Toolbar in the titlebar: sidebar toggle, notifications bell with badge, new workspace | cmux, Termius | S | 0.3.0 | todo |
| 2 | Strong selected row + a status line per workspace (running command, "Done", latest note, dimmed once read) | cmux | S | 0.4.0 | todo |
| 3 | Dirty-tree marker on the branch (`main*`) | cmux | S | 0.5.0 | todo |
| 4 | Pane header: current command / title, split and close buttons, unread dot | cmux, Prompt 3 | M | 0.6.0 | todo |
| 5 | Command palette (⇧⌘P): fuzzy search over actions and workspaces | cmux, Termius | M | 0.7.0 | todo |
| 6 | Open a workspace that runs a command (`vmux new --cmd`, `vmux ssh host`) | cmux, Termius, Core Shell | S | 0.8.0 | todo |
| 7 | Linked pull request number + state on the branch line (via `gh`, when installed) | cmux | M | 0.9.0 | todo |
| — | Tabs inside a pane | cmux, Termius | L | later | — |
| — | In-app browser pane | cmux | L | later | — |

Skipped on purpose: SFTP / vaults / cloud sync (Termius), AI autocomplete (Termius), Vision Pro (Prompt).
