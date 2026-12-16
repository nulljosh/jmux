<!-- covers: 1-10, 16, 25, 40, 45, 49 -->
# 1. The first workspace

Open jmux and you get a terminal with a list down its left side. That list is most of what makes jmux different, so this chapter starts there.

## Installing it

Open the Terminal app that came with your Mac and type:

```shell
brew tap nulljosh/jmux https://github.com/nulljosh/jmux
brew install --cask jmux
```

If your Mac doesn't know `brew`, download `jmux.dmg` from the latest release on GitHub and drag jmux into Applications. Either way, jmux can update itself from then on: Settings, Check for Updates.

## Workspaces

Each row in the list is a **workspace**: one job, with its own folder, its own splits and its own agents. Press Command and N for a new one, or open a folder as one:

```shell
jmux ~/code/shop
```

The row tells you what you would otherwise have to go and look up: the git branch, with a star when something isn't committed, the pull request if there is one, the ports a server there is listening on, and one line about what is going on. When an agent starts, the row takes its name from what you asked for.

Right-click a row to pin it to the top, give it a colour or put it in a group. Command and 1 to 9 jump straight to one.

## Panes

A workspace is split into **panes**, and each pane is its own terminal. Command and D splits to the right, Shift, Command and D splits down. A pane can hold tabs too (Command and T), and Shift, Command and Return makes one pane fill the window until you press it again.

Panes aren't only for text. Click a port on a row and the page your server is showing opens beside your terminal. Command-click a Markdown file or a picture and you see it rendered. Command-click `total.swift:42` and your editor opens at line 42.

## Finding anything

Shift, Command and P opens the **command palette**, a search box for everything jmux can do. Type a few letters of what you want. If you only remember one shortcut from this book, make it that one.

Command and F searches a pane. Option, Command and F searches all of them at once, back through everything they printed.

## Small things that add up

`jmux files` opens a folder in a pane, with a filter at the top. `jmux run app.py` runs a file with the right tool for its language, and there are about fifty it knows. `jmux layout save web` keeps a workspace's splits, so the next project can start in the same shape. Option, Command and B shows a column on the right for the tools you always want to see.

And `jmux doctor` looks over everything jmux works with and prints the command that fixes what is missing.

## It remembers

Quit jmux and open it again, and your workspaces come back with their splits, folders and the text that was on screen. Claude Code carries on with the conversation it was in. Put `detach = true` in the settings file and the shells never stop in the first place: a small helper called `jmuxd` keeps them running while the app is closed.

> **Try it yourself** Press Command and D. In the new pane, type `jmux split down`. Then press Shift, Command and P, type `zoom` and press Return.

## Summary

A workspace is one job, a pane is one terminal, and the palette finds the rest. Next: what happens when there is an agent in those panes.
