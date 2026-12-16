<!-- covers: 15, 81-90 -->
# 10. Packs

jmux can be added to in four ways. A **plugin** is a small script that puts a badge on each row, like "3 to-dos". A theme changes the colours. A runner tells `jmux run` what to do with a kind of file it doesn't know. And flows you have met.

A **pack** is a folder with any of those in it, so that a set of them installs as one.

```shell
jmux pack search
jmux pack add web-checks
```

## Reading before you say yes

Before a pack is installed, you see this:

```text
repo-badges 1.0.0 by jmux
To-dos, stashes and how far behind main a branch is, on each row
From the jmux catalog

Runs by itself, as you, in each workspace's folder:
  behind.2m.sh  every 2m
  stash.30s.sh  every 30s
  todo.30s.sh   every 30s
```

"As you" means what it says: a plugin is a script, and it can do what you can do. So the review puts what runs by itself first, and tells you where it came from. What you say yes to is kept under a fingerprint of its contents, and that is what gets installed. If a file changes in between, jmux refuses.

The other three parts are kept on a shorter lead. A theme may set colours and nothing else. A flow from a pack sees only the values you hand it, and can't read your Keychain. A runner is only used for files jmux couldn't run before.

## Who made it

An author can **sign** a pack. The signature is made with a key that stays on their Mac, and it breaks if anyone changes a single letter. Once you have a signed pack, every update has to carry the same signature, so somebody who takes over a name can't slip you a new version.

## Updates, and back

`jmux pack update` says what is newer and which files are different. `jmux pack back web-checks` returns to the version you had.

## Making one

`jmux pack new my-pack` writes a folder to start from. `jmux pack check` tells you what is wrong with it, `jmux pack sign` signs it, and `jmux pack submit` writes the request to have it listed. Anyone can install it from GitHub without asking: `jmux pack add your-name/my-pack`.

> **Try it yourself** Type `jmux pack show web-checks`. It shows the review and installs nothing.

## Summary

Easy to add, shown before it runs, and one command to go back. Next: all of it, put together.
