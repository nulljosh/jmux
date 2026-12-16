<!-- covers: 12, 36-37, 42-43, 46 -->
# 3. A branch for every agent

Two agents in one folder will trip over each other. One runs the tests while the other is halfway through a change. Git has an answer for that, and jmux makes it one command.

## Worktrees

A **branch** is a line of work in git. A **worktree** is a second copy of your project's files, in a folder of its own, that sits on its own branch. It shares its history with the first, so it costs almost nothing.

```shell
jmux worktree new-checkout --cmd "claude"
```

That makes the branch, makes the folder next to your project, opens a workspace there and starts an agent in it. The agent can break anything it likes. Your own folder doesn't change.

![Each agent works in a worktree of its own, and the branches come back together in main.](art/worktrees.svg)

A new worktree gets a copy of `node_modules`, so a web project runs right away. Anything else it needs first, like `uv sync` for Python, you set once with `jmux worktree setup "uv sync"`.

Working from a list of issues on GitHub? `jmux issue 12` does all of this for issue 12 and tells the agent to read it.

## Reading what it did

Option, Command and D opens the **diff**: every line the agent added or took away, next to the agent itself. Click a line and write what's wrong with it. When you are done, all your comments go to the agent as one message.

Shift, Option, Command and D shows the whole branch, not only what isn't committed yet.

## Taking it back

Each time you send Claude Code a message, jmux first takes a picture of your files. If the answer was a mess:

```shell
jmux undo
```

puts the files back to how they were before that message. `jmux turns` lists every picture with the message it belongs to. If undoing was the mistake, `jmux undo` once more brings it all back.

## Finding an old conversation

You solved this in October, with an agent, in some folder. Shift, Command and J opens the **session vault**, which searches everything you ever asked Claude Code on this Mac. You can carry on from there, or from any message in the middle, as a new conversation. The old one isn't touched.

## Cleaning up

Old worktrees pile up. `jmux worktree clean` removes the ones whose branch has been merged. It leaves anything with changes you haven't committed. That command exists because someone on Reddit asked where the old ones go, and it was a good question.

> **Try it yourself** In a project, type `jmux worktree try-it`. Change a file there, then look at the same file in your own folder. Put the change back with `git checkout .` and type `jmux worktree remove`. Try it once without putting the change back, too: it refuses.

## Summary

One branch, one folder, one agent. You read the diff and you decide. Next: agents that can use the thing they are building.
