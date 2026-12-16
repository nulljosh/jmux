<!-- covers: 91-100 -->
# 11. From an issue to a release

Somebody writes on GitHub: "It says 3 items, but I have 4." What has to happen before that person has a fixed app? Quite a lot, and most of it isn't writing code.

```shell
jmux ship 12
```

takes issue 12 the whole way, and stops for you three times.

![Seven steps from the issue to the release, and the three where you say yes.](art/ship.svg)

## The plan

An agent reads the issue and looks for the cause. It may not change anything yet. It writes a plan of at most forty lines: what is wrong, what it will change, how to show it and what could break.

Then it waits. This is the cheapest moment to say no.

```shell
jmux ship show 12
jmux ship yes 12
jmux ship back 12 "the total is right, the list is wrong"
```

## Showing it

Next the agent writes a flow that does what the issue describes. jmux plays it on the code as it is, and it has to **fail**. If it passes, it doesn't show the problem, and the agent hears so.

This step sounds fussy. It is the one that makes the rest worth anything. Once you have seen a test fail for the right reason, its passing means something.

## Fixing and proving it

Now the agent fixes the cause. jmux plays the same flow, checks that nobody has edited it in the meantime, runs your tests, and plays every other flow you have. What fails goes back to the agent, three times at most. After that it is yours.

When everything passes you get the diff and the list of proofs, and it waits for your second yes. That yes is for the exact version you are looking at. If anything changes after it, even by a letter, the proofs run again and you are asked again.

## Out the door

Your yes opens the pull request, written from the plan and the proofs. jmux watches GitHub's checks. A failure goes back to the agent, and the new diff comes back to you.

With everything green it asks for the third time. Yes merges it, and if you told jmux how your project is released, it runs that command in a clean copy of exactly what was merged:

```shell
jmux ship set check "npm test"
jmux ship set release "./scripts/release.sh"
```

## Why three

An agent could be told to press on by itself. jmux doesn't offer it. The plan, the diff and the release are the three places where a person who knows the project sees in a minute what a machine can miss for an hour. The yes has to come from you: a terminal you are typing in, the window, or your phone. An agent that tries it from its own pane is turned down. It runs as you, so nothing can stop one that is determined to cheat, but it won't happen by accident.

> **Try it yourself** Open an issue in a project of your own, about something small and real. Then `jmux ship` it, and send the first plan back at least once.

## Summary

A failing flow, a fix, a proof, and three times your yes. Next: how the app itself is put together.
