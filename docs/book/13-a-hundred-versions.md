<!-- covers: -->
# 13. A hundred versions

## How it is tested

`./qa.sh` starts a hidden jmux with settings of its own and puts it through a thousand checks: it opens panes, starts pretend agents, plays flows, and quits and comes back. Nothing on your screen moves. Where a check needs something outside the Mac, like GitHub, an iPhone or another computer, it gets a **stand-in**, a small script that answers the way the real one would.

The same checks run on GitHub's Macs for every change. Nothing is released until they have all passed there.

## Two lessons from red

For a while that was harder than it sounds. On the way to version 60, the checks passed on the Mac they were written on and failed on GitHub, and there turned out to be two kinds of reason.

The first wasn't a failure at all. All of GitHub's newer Macs were busy, and a run that never started looks just as red as one that broke. That is why jmux tells the two apart, for your runs and for its own.

The second was real. Some checks did something, waited two and a half seconds, and looked. On a fast Mac that is plenty. On a slow one it isn't. And those Macs have names eighty letters long, which wrapped in the prompt and wiped out the very line a check was reading. A good check doesn't wait for a time. It waits for the thing, and gives up only after much longer than it could ever need. Those checks were rewritten, and from then on every version also had to pass here in slow motion before it went up.

## The long way

| Versions | What they were about |
|---|---|
| 1 to 10 | A good terminal that knows about agents and keeps running |
| 11 to 17 | A crew from a checklist, the fleet, plugins, the plan meter |
| 18 to 35 | Agents that use what they build: the simulator, Mac apps, flows |
| 36 to 50 | Every day: undo, ready-made worktrees, schedules, costs, saved layouts |
| 51 to 60 | Agents you can leave alone: budgets, checks, races and scores |
| 61 to 70 | Working with other people |
| 71 to 80 | A memory for tests, and GitHub's Macs |
| 81 to 90 | Packs, and a catalog of them |
| 91 to 100 | From an issue to a release |

Every one of them is in `docs/dev/versions.md`, a line each.

The first version is from 29 November 2026 and number 100 was written on 16 December. The numbers went up that quickly because an agent wrote most of the code, with a person choosing what came next, and because a version here is one idea, finished and checked. Several of the best ideas came from strangers: the cleanup command, worktrees that set themselves up, the advice on when one agent is enough.

That last one is worth ending on. Often one agent is enough. Start with one, read what it does, and add a second when you catch yourself waiting.
