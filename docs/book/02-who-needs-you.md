<!-- covers: 11, 14, 38-39, 41, 44, 47-48 -->
# 2. Who needs you

An agent is always doing one of three things. It is working, it is waiting for you, or it has finished and is sitting there. The trouble with four agents is knowing which is which.

![An agent is working, blocked or idle, and jmux shows which.](art/states.svg)

## Letting jmux know

Type this once:

```shell
jmux hooks setup
```

It adds a few lines to the settings of Claude Code, Codex and Gemini CLI, so that each of them tells jmux when its state changes. These lines are called **hooks**. From then on, every pane with an agent in it says so, and for how long.

Agents without hooks, like Aider or OpenCode, show as working while they print and idle when they go quiet. jmux can't tell when one of those is asking you something, and it doesn't pretend to.

## When one is blocked

A **blocked** agent has stopped to ask you something, usually whether it may run a command. Its pane gets a ring, its row turns orange, and the Dock icon counts it.

You don't have to go there. Shift, Command and I opens a list of every agent that is waiting, with its question, and buttons to allow or deny, and a box to answer in words. The same works from any terminal:

```shell
jmux agents
jmux allow api
jmux reply api "use the staging key"
```

## From the couch

There is an iPhone app too. Turn on Settings, iPhone, and point the phone's camera at the code. You see every agent, what its screen says, and the same three answers. It talks straight to your Mac with a key that was in that code, so nothing passes through anybody's server.

Other Macs work the same way. Copy the link from one Mac's settings, paste it into Settings, Fleet on another, and its agents appear in your list. This is the **fleet**.

## Agents talking to agents

The same commands work for an agent, so one can wait for another. `jmux wait api --until done` comes back when the agent in "api" has finished, and `jmux wait api --text "ready on"` when those words show up on its screen. `jmux msg api "the new field is called total"` leaves it a message that it reads when its turn is over.

`jmux schedule "every weekday 9:00" "update the dependencies"` starts one while you are still making coffee.

## Staying under the limit

If you have a Claude plan, the foot of the sidebar shows how much of it you have used, and which workspaces used it. Close to the limit, jmux holds new prompts and sends them by itself when the plan resets, so an agent doesn't stop halfway through a job. `jmux cost` shows what each conversation came to. An idle agent costs nothing but memory, and `jmux hibernate` gets that back until you wake it.

> **Try it yourself** Start `claude` in a pane and ask it to list the files in your project. Watch the row while it works, when it asks, and when it is done.

## Summary

Working, blocked, idle. jmux watches so that you don't have to, and you can answer from wherever you are. Next: how to let several agents loose in one project without them getting in each other's way.
