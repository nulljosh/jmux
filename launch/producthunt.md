Post: https://www.producthunt.com/products/jmux-2?launch=jmux-2 (scheduled for 2026-12-14, 12:01 a.m. PT)

Name (<=40 chars):
jmux

Tagline (<=60 chars):
A Mac terminal that shows which coding agent needs you

Description (<=260 chars):
Run Claude Code, Codex and other agents side by side. The sidebar shows which is working, done or waiting on you. Review diffs, answer prompts and test iPhone apps in one window. Native, free and open source, for macOS 13 or later.

Topics (3):
Developer Tools, Mac, Open Source

First comment (maker story):
Hi, I'm Josh, I built jmux.

When you run several coding agents at once, the hard part is knowing which one stopped to ask you something. jmux is a terminal built around that. Every agent gets a row in the sidebar that says working, idle or needs you, and the one waiting on you turns orange. You can allow, deny or reply from one panel without hunting for the right tab.

The rest grew from using it. A pane shows the agent's diff and you click a line to comment on it. A checklist can become one agent per line, each in its own git worktree. An iPhone simulator sits beside the terminal, and the agent can build your app, tap through it by name and replay that as a test.

It is native Swift, not Electron, and runs on Apple Silicon and Intel from macOS 13. There is no account and no telemetry. It works best with Claude Code, which reports its state through hooks. Codex reports when a turn ends, and anything else runs like it would in any terminal.

There is an iPhone app for answering agents too. It is not on the App Store yet, so for now you build it from the repo.

jmux is free and open source under Apache 2.0. Tell me which agent you use and what it should tell you.

Pricing line:
Free.

Links:
Web: https://jmux.jaybulb.com
GitHub: https://github.com/nulljosh/jmux
