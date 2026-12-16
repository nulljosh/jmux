#!/bin/sh
# jmux plugin: this branch's latest GitHub Actions run, on the workspace's row. Needs gh.
command -v gh >/dev/null || exit 0
[ -n "$JMUX_BRANCH" ] || exit 0
git remote get-url origin 2>/dev/null | grep -q github.com || exit 0
line=$(gh run list --branch "$JMUX_BRANCH" --limit 1 --json status,conclusion,url,databaseId \
  -q '.[0] | "\(.status) \(if .conclusion == "" then "none" else .conclusion end) \(.url) \(.databaseId)"' 2>/dev/null)
[ -n "$line" ] || exit 0
set -- $line
case "$1 $2" in
  "completed success") echo "CI passed | color=green" ;;
  "completed failure") echo "CI failed | color=red" ;;
  completed*) echo "CI $2 | color=grey" ;;
  *) echo "CI running | color=yellow" ;;
esac
echo "---"
echo "Open the run | href=$3"
echo "Watch it here | send=gh run watch $4 --interval 60"
[ "$2" = failure ] && echo "Re-run the failed jobs | run=gh run rerun $4 --failed"
exit 0
