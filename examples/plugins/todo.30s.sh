#!/bin/sh
# jmux plugin: how many TODO and FIXME lines this repo's tracked files have.
git rev-parse --git-dir >/dev/null 2>&1 || exit 0
n=$(git grep -c -E 'TODO|FIXME' 2>/dev/null | awk -F: '{s += $NF} END {print s + 0}')
[ "$n" = 0 ] && exit 0
echo "$n todo$([ "$n" = 1 ] || echo s) | color=orange"
echo "---"
echo "List them | send=git grep -n -E 'TODO|FIXME'"
