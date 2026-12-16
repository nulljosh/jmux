<!-- covers: 61-70 -->
# 8. Together

Everything so far was you and your agents. Other people have agents as well.

## Showing someone

Right-click a workspace and choose Share. You get a link that works for eight hours and for that workspace only. Your friend pastes it into their jmux and sees your screen, live, and can leave a comment.

A comment never goes to the agent by itself. It waits for you in `jmux comments`, and `jmux comments give 2` passes one on if you agree with it. That is on purpose: text from somebody else shouldn't be able to tell your agent what to do.

With `--control` the other person can type too. That is the same as letting them sit at your keyboard, so mean it.

## Handing over

```shell
jmux handoff "the button is left"
```

packs your branch, the changes you haven't committed and your note into one file. Send it any way you like. On the other side, `jmux handoff take` unpacks it into a worktree, ready to go on, with an agent if they want one. Files git ignores, where passwords tend to live, stay with you.

## Two agents, one file

When two worktrees change the same file, both rows say so, hours before git would have told you at the merge. `jmux overlaps` lists them.

## Settings that travel with the project

A file called `jmux.json` in the project can say how its tasks are checked, what a new worktree needs and what its everyday commands are. Anyone who clones the project gets it.

The commands in it are only suggestions, though. `jmux trust` shows them, and nothing runs until you have read them and typed `jmux trust --yes`. A project you downloaded five minutes ago doesn't get to run things on your Mac.

## Monday morning

`jmux standup` writes down what got done since the last working day, by you and by your agents, what is under way, and what is waiting for an answer.

> **Try it yourself** Share a workspace with yourself: paste the link into a second Mac, or ask a friend on the same network. Leave a comment and see where it lands.

## Summary

Share one workspace, not the whole Mac. Hand over a branch, not a story about it. Next: what happened every time you ran your tests.
