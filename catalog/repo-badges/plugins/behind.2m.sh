#!/bin/sh
# jmux plugin: how many commits of origin's main branch this branch doesn't have yet. It reads what was last fetched.
git rev-parse --git-dir >/dev/null 2>&1 || exit 0
main=$(git symbolic-ref -q --short refs/remotes/origin/HEAD) || exit 0
n=$(git rev-list --count "HEAD..$main" 2>/dev/null) || exit 0
[ "$n" = 0 ] && exit 0
echo "$n behind | color=blue help=Commits on $main that are not here"
echo "---"
echo "See them | send=git log --oneline HEAD..$main"
echo "Fetch again | run=git fetch -q origin"
