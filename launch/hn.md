Show HN: Jmux – a Mac terminal that shows which coding agent needs you

Link: https://github.com/nulljosh/jmux

Not posted. The nulljosh account is too new for Show HN (karma 1 on 2026-12-13). Comment on other threads first, then try again.

HN doesn't want generated comments, so write the first one yourself. Facts to use:
- Why: several agents running, and no way to tell which one had stopped to ask something.
- The sidebar says working, idle or needs you. Claude Code reports it through hooks, Codex when a turn ends.
- Swift and AppKit, with SwiftTerm for the terminal. macOS 13 or later, Apple Silicon and Intel.
- The `jmux` command talks to the app over a Unix socket, so scripts can drive it.
- No account, no telemetry, Apache 2.0.
- What it doesn't do well yet, and what you'd like people to try.
