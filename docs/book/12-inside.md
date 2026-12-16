<!-- covers: -->
# 12. Inside jmux

jmux is written in Swift, Apple's language, and it is small enough to read. This chapter is a map.

![Your shells, the command and your phone all talk to one app.](art/inside.svg)

## The app and the command

The app draws the windows. The command, `jmux`, is a single shell script in `bin/`. They talk over a **socket**, a file on your Mac that two programs can have a conversation through. `jmux split down` writes one line to the socket, the app does it, and writes one line back.

So everything you can click, a script can do. Agents use the same command you do, and that is why they can open a browser, message each other or ask what is going on.

## How it knows

When a pane starts, jmux gives its shell a few extra lines that report the folder you are in and the command that is running. Your own settings files are never changed. The hooks from chapter 2 do the same for agents: each is just a call to `jmux` with a short message.

## Where things are kept

Your settings are in `~/.config/jmux/config`, next to your plugins, layouts and packs. What jmux remembers by itself, like the workspaces, the test runs and the issues on their way, is in `~/Library/Application Support/jmux`, readable by you alone.

There is no account, and jmux doesn't report on you. It goes to the network when you ask it to: for an update, for GitHub, for the catalog of packs, or to reach your phone.

## The files to read first

| File | What is in it |
|---|---|
| `AppState.swift` | Workspaces, and what happens to them |
| `PaneView.swift` | One terminal on the screen |
| `Attention.swift` | Who needs you, and answering them |
| `Flows.swift` | The flow language |
| `Tasks.swift` | A crew from a checklist |
| `Packs.swift` | What a pack is, and what it may not do |
| `Ship.swift` | Chapter 11 |

The letters on the screen are drawn by SwiftTerm, a terminal by Miguel de Icaza that anyone may use. jmux is the part around it.

> **Try it yourself** `jmux events` prints what happens as it happens. Leave it running in one pane while you open, split and close others.

## Summary

One app, one script, one socket. Last: how it is tested, and how it got here.
