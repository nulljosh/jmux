<!-- covers: 22-23, 26-28, 35 -->
# 5. Flows

A **flow** is a list of steps in a text file. jmux plays the steps one by one, and stops at the first one that doesn't work. If you have ever written down how to reproduce a bug, you have written most of a flow.

```text
# Sign in and see your orders
browser open http://localhost:3000
browser fill Email "me@example.com"
browser fill Password ${PASSWORD}
browser click "Sign in"
browser wait text "Your orders"
```

Save that as `flows/orders.flow` and play it with `jmux flow run flows/orders.flow`. When it fails, you get the line, the reason and a picture of the screen at that moment.

## Four ways to make one

Write it yourself, as above. Press Record in the simulator's pane and use the app: your taps become steps. Let an agent do something once, then `jmux flow save flows/orders.flow` keeps the steps it took. Or say what you want in words:

```shell
jmux flow gen "sign up and open settings"
```

That one explores the app by itself until it finds a way. It never taps Delete, or anything that buys or sends, unless you asked for it.

## The language

There isn't much of it. `set NAME value` and `${NAME}` fill in words. `secret PASSWORD "My App"` reads a password from your Mac's Keychain and never shows it. `repeat 3` up to `end` does a block three times. `include signin.flow` plays another flow first.

To check something, end with `wait`, `expect` or `match`. `expect count "img:not([alt])" 0` fails if any picture on a page has no description. `sim match home.png` compares the screen with a saved picture and, when they differ, shows you where, in pink.

## All of them at once

```shell
jmux test
```

plays everything in `flows/` and tells you what passed. When a button was only renamed, the failure says so ("did you mean Log In?"), and `jmux flow fix` corrects the line.

> **Try it yourself** Write a flow of three lines that opens your own site and waits for a word you know is there. Then change the word to one that isn't, and look at what `jmux test` says.

## Summary

A flow is a description of what should happen that a computer can check. The rest of this book leans on them. Next: the same flow on every screen size.
