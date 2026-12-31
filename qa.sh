#!/bin/sh
# Headless QA: launches jmux off-screen with its own socket + config, drives it via the CLI, prints PASS/FAIL.
# Usage: ./qa.sh [shots-dir] [file]   (screenshots land there; default: a temp dir)
# With no file it runs every qa/[0-9]*.sh in turn. CI gives each one a Mac of its own.
cd "$(dirname "$0")"
if [ -z "$2" ]; then
  bad=0
  for f in qa/[0-9]*.sh; do echo "== $f"; ./qa.sh "$1" "$f" || bad=1; done
  [ $bad -eq 0 ] && echo "ALL FILES PASS" || echo "SOME FILES FAILED"
  exit $bad
fi
[ -f "$2" ] || { echo "no such QA file: $2" >&2; exit 2; }
. qa/setup.sh
launch
. "./$2"
$CLI quit >/dev/null 2>&1; sleep 0.5; kill $PID 2>/dev/null

grep -i "error\|exception\|ambiguous" "$DIR/log" | head -3
echo "shots: $SHOTS"
[ $ran -gt 0 ] || { echo "FAIL no checks ran"; exit 1; }
[ $fails -eq 0 ] && echo "ALL PASS ($ran checks)" || { printf '%s' "$failed"; echo "$fails of $ran FAILED"; exit 1; }
