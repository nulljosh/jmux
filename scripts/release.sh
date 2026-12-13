#!/bin/sh
# scripts/release.sh <version> <roadmap row #> <message>: bump Info.plist, mark the roadmap row done, commit, tag.
set -e
cd "$(dirname "$0")/.."
v=$1; row=$2; msg=$3
build=$(( $(/usr/libexec/PlistBuddy -c "Print :CFBundleVersion" Resources/Info.plist) + 1 ))
/usr/libexec/PlistBuddy -c "Set :CFBundleShortVersionString $v" -c "Set :CFBundleVersion $build" Resources/Info.plist
[ -n "$row" ] && sed -i '' -E "s/^(\| $row \|.*)\| todo \|$/\1| done |/" docs/roadmap.md
git add -A
git commit -q -m "$v: $msg

Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>
Claude-Session: https://claude.ai/code/session_01DJE7E3oXcmhh6QwmdDj1RK"
git tag "v$v"
git log --oneline -1
