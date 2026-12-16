# Preface

This book is about one Mac app, jmux, and a way of working that is only a couple of years old: you, and several programs that write code for you, all at the same time.

A program like that is called an **agent**. You give it a job in plain words, it reads your project, changes files, runs commands and tells you when it is done or stuck. Claude Code, Codex and Gemini CLI are agents, and they all live in a **terminal**, the window where you type commands to a computer.

One agent is easy to keep an eye on. Three are not. One is waiting for an answer in a window you can't see, one has finished, and one is about to change a file the first one is also changing. jmux is a terminal built for that. It shows every agent you have running, which one needs you, and what each one did.

## Who this book is for

You have used a terminal a little, and you have a project kept in **git**, the tool that remembers every version of your files. You don't need to have used an agent before. Every new word is explained the first time it appears, in **bold**, and the back of the book lists them all.

## How to read it

The first three chapters are the ones everybody needs. After that, read what you are curious about: each chapter stands on its own and ends with something to try.

A block like this one is something to type into a pane of jmux:

```shell
jmux doctor
```

> **Note** This book is kept next to the app's own code. When a big version comes out without a page here that covers it, the script that builds the book stops and says so.

## What you need

A Mac with macOS 13 or later, Apple Silicon or Intel. Everything else is optional. The chapters about iPhone apps need Xcode, and the ones about GitHub need `gh`, GitHub's own command.
