<!-- covers: 13, 17, 51-60 -->
# 7. A crew

You have a list of nine small things to fix. Each would take you ten minutes, and you would rather read nine diffs than write them.

```text
- [ ] The total is wrong when the cart is empty
- [ ] Dates show in American order
- [ ] after 1: Add a test for the empty cart
```

```shell
jmux tasks start TODO.md
```

Each open line gets a worktree, a workspace and an agent, three at a time. A line that begins with `after 1:` waits until the first one is in. When one is done, its row says what it changed, and `jmux tasks merge 2` brings it into your branch and ticks the line.

No list yet? `jmux tasks plan "add sign in with Apple"` has an agent read the project and write one for you to edit.

## Done means it passes

Agents say "done" easily. So give jmux a way to check:

```shell
jmux tasks check "npm test"
```

Now, when an agent stops, jmux runs your tests in that agent's folder. If they fail, the end of the output goes back to the agent with a request to fix it. Only a pass counts as done.

## What it may cost

```shell
jmux tasks start TODO.md --budget 2 --total 10
```

Two dollars for each task, ten for the lot. An agent that gets there is stopped, and its row says so. You can give it more, or give the task to another agent with `jmux tasks retry 3 "claude --model opus"`.

## Which agent is best at this

People argue about this. You can measure it. `jmux bench` takes tasks you have already finished, puts the project back to how it was before each one, and lets every agent you name try again. Your own tests decide who passes, and the table shows what each success cost. `jmux tasks race` does it live: the same task for several agents, and you keep the one you like.

> **Try it yourself** Write two lines that have nothing to do with each other, and start them with `--max 2 --budget 1`. Read both diffs before you merge either.

## Summary

A list, a check and a budget. The check is the part that matters most. Next: more than one person.
