<!-- covers: 24, 29-34, 50 -->
# 6. Every device

It works on your phone. Does it work on a small one, in the dark, with the text set large?

## The matrix

```shell
jmux test flows --devices "iPhone SE, iPhone 15 Pro Max, iPad" --appearance light,dark --text default,large
```

That plays every flow twelve times, once for each combination. At the end there is one picture, `sheet.png`, with the last screen of every run side by side. Failures have a pink outline. You can see in ten seconds which screen breaks, and it is nearly always the small one with the large text.

## Pictures for the App Store

The App Store wants screenshots in exact sizes. `jmux shots` plays your flows on the devices you name, with the clock at 9:41 and the battery full, and keeps the last screen of each. The comment on the flow's first line becomes the caption.

## When the network is the problem

`jmux sim net` starts a small server on your Mac and shows every request your app sends to it. `jmux sim mock GET /api/user user.json` answers one from a file. Now you can see what your app does when the server says no, without waiting for a real one to have a bad day.

## A film of it

`jmux test --video failed` records the phone while each flow plays and keeps the films of the ones that failed. On a Mac you can't sit in front of, like GitHub's, that is often the quickest way to see what happened.

## Slow, heavy, crashed

`jmux sim perf launch --budget 2s` fails when the app takes more than two seconds to appear. `--budget 300MB` does the same for memory. `jmux sim crashes` lists every crash of the last hour with the file and the line it happened on. All three are steps in a flow too, so the slow change is caught on the day it is made.

> **Try it yourself** Run one flow on two devices with `--text default,large`, and open `jmux-results/sheet.png`.

## Summary

One flow, every screen. Android and real iPhones aren't in here yet: the simulators came first. Next: more than one agent on purpose.
