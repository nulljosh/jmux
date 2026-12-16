<!-- covers: 18-21 -->
# 4. Hands and eyes

An agent that writes a sign-in page and never opens it is guessing. This chapter gives it a browser, an iPhone and your Mac's own apps.

## A browser

```shell
jmux browser open localhost:3000
jmux browser snapshot
```

The first line opens a page in a pane. The second lists what is on it: headings, buttons and fields, each with a short name like `e4`. Then an agent can use them:

```shell
jmux browser fill Email "me@example.com"
jmux browser click "Sign in"
jmux browser wait text "Welcome"
```

You see it happen, in the pane next to the agent.

## An iPhone

If you have Xcode, `jmux sim open` puts an iPhone in a pane. It is Apple's own **simulator**, an iPhone that runs on your Mac, without its separate window. `jmux sim run` builds the project in the folder and starts it there.

The agent finds things by name, the way VoiceOver does for people who can't see the screen:

```shell
jmux sim ui
jmux sim tap "Sign In"
jmux sim fill Email "me@example.com"
jmux sim shot
```

`sim ui` lists what is on the screen. `sim shot` takes a picture that the agent can look at. You can use the phone too: click on it and type.

Because it goes by name, a button that has no name can't be tapped. That turns out to be useful. `jmux sim audit` lists every control a blind person couldn't use, every target too small for a thumb, and all the text that is too faint to read.

## Mac apps

`jmux mac` does the same for the apps on your Mac, in the background, without moving your mouse:

```shell
jmux mac click Notes "New Note"
jmux mac type Notes "Milk, eggs"
```

It needs your permission first, in System Settings, and `jmux mac allow` takes you there. Password managers, Keychain Access, System Settings and jmux itself are off limits, whatever an agent asks for.

> **Try it yourself** Type `jmux browser open https://example.com`, then `jmux browser snapshot`. Click the link it lists, by name.

## Summary

Open it, look at it, press its buttons. Next: how to write those steps down, so they can be played again tomorrow.
