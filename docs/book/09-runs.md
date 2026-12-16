<!-- covers: 71-80 -->
# 9. Every run

A test that fails is easy. A test that fails on Tuesdays is not. For that you need a memory.

## The history

jmux keeps every `jmux test`: which flows passed, at which version of the code, how long each took, and the picture or video of the ones that didn't.

```shell
jmux runs
jmux runs show 12
jmux runs compare
```

The last one compares the newest run with the one before it, and says what broke, what is fixed and what got slower. Window, Test Runs shows the same list with the pictures next to it.

## Flaky

A test that passes and fails with nothing changed in between is **flaky**. Flaky tests are worse than no tests, because they teach you to ignore red.

`jmux test --retries 1` gives a failing flow a second go. Plenty of tools do that and stay quiet about it. jmux says "passed on try 2", and `jmux runs flaky` keeps a list, so you know which ones to repair.

## Only what you touched

Put `# covers: src/login/**` at the top of a flow, and `jmux test --changed` skips that flow when nothing in there has changed. A flow that doesn't say what it covers always runs, so forgetting the line costs you time and never a bug.

## On somebody else's Macs

```shell
jmux cloud setup
jmux test --cloud
```

The first line writes a **workflow**, a file that tells GitHub what to run, and from then on every pull request is tested on GitHub's Macs, the flows shared out between two of them. The second runs what you have now, over there, and brings the results back into your history as if they had run here. Your Mac stays free.

GitHub doesn't always have a Mac to lend you. When that happens the run says it was cut off, which is a different thing from failing, and the book comes back to that in chapter 13.

> **Try it yourself** Run `jmux test` twice, with a small change in between, and then `jmux runs compare`.

## Summary

Keep every run, name the flaky ones, skip what didn't change. Next: things other people made.
