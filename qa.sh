#!/bin/sh
# Headless QA: launches jmux off-screen with its own socket + config, drives it via the CLI, prints PASS/FAIL.
# Usage: ./qa.sh [shots-dir] [file]   (screenshots land there; default: a temp dir)
# With no file it runs every qa/[0-9]*.sh in turn. CI sets JMUX_JOBS to run that many side by side on one Mac.
cd "$(dirname "$0")"
if [ -z "$2" ] && [ "${JMUX_JOBS:-1}" -gt 1 ]; then
  logs=$(mktemp -d /tmp/jmuxqa-logs.XXXX); bad=0
  # The biggest file first, so the longest one isn't left running alone at the end.
  ls -S qa/[0-9]*.sh | xargs -P "$JMUX_JOBS" -I{} sh -c 's=$(date +%s); ./qa.sh "$1" "$3" > "$2/${3##*/}.log" 2>&1; r=$?
    echo "$3: exit $r after $(($(date +%s) - s))s"; exit $r' sh "$1" "$logs" {} || bad=1
  for f in qa/[0-9]*.sh; do
    echo "== $f"; cat "$logs/${f##*/}.log"
    grep -q '^ALL PASS' "$logs/${f##*/}.log" || { echo "FAIL $f didn't pass to its end"; bad=1; }
  done
  [ $bad -eq 0 ] && echo "ALL FILES PASS" || { echo "SOME FILES FAILED"; grep -h '^FAIL' "$logs"/*.log | sort -u; }
  exit $bad
fi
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
