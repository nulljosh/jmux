#!/bin/sh
# jmux plugin: how many stashes this repo has.
git rev-parse --git-dir >/dev/null 2>&1 || exit 0
n=$(git stash list | wc -l | tr -d ' ')
[ "$n" = 0 ] && exit 0
echo "$n stashed | color=teal"
echo "---"
echo "List them | send=git stash list"
echo "Show the newest | send=git stash show -p"
