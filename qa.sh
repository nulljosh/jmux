#!/bin/sh
# Headless QA: launches vmux off-screen with its own socket, drives it via the CLI, prints PASS/FAIL.
cd "$(dirname "$0")"
APP=build/vmux.app/Contents/MacOS/vmux
DIR=$(mktemp -d /tmp/vmuxqa.XXXX)
export VMUX_QA=1 VMUX_QA_DIR="$DIR" VMUX_SOCKET="$DIR/vmux.sock"
CLI=bin/vmux
"$APP" >"$DIR/log" 2>&1 &
PID=$!
fails=0
check() { if [ "$2" = "$3" ] || printf '%s' "$2" | grep -q -- "$3"; then echo "PASS $1"; else echo "FAIL $1 (got: $2)"; fails=$((fails+1)); fi; }
i=0; while [ ! -S "$VMUX_SOCKET" ] && [ $i -lt 50 ]; do sleep 0.1; i=$((i+1)); done
check "socket ping" "$($CLI ping)" pong
check "one workspace at launch" "$($CLI list | wc -l | tr -d ' ')" 1
$CLI send 'cd /tmp && clear\n' >/dev/null; sleep 1.5
check "OSC 7 cwd tracking" "$($CLI ping >/dev/null; printf 'state\n' | nc -U "$VMUX_SOCKET" | cut -f4)" /tmp
WS2=$($CLI new "$PWD" agents)
check "new workspace" "$($CLI list | wc -l | tr -d ' ')" 2
sleep 1.5
check "git branch in sidebar" "$(printf 'state\n' | nc -U "$VMUX_SOCKET" | cut -f5)" main
$CLI split right >/dev/null; $CLI split down >/dev/null
check "split panes" "$(printf 'state\n' | nc -U "$VMUX_SOCKET" | cut -f2)" 3
$CLI select 1 >/dev/null
# OSC 777 from a background workspace's shell should ring it
$CLI select 2 >/dev/null
P=$(printf 'state\n' | nc -U "$VMUX_SOCKET" | cut -f1)
$CLI select 1 >/dev/null
$CLI send "printf '\\033]777;notify;Claude;Needs input\\007'\\n" "$P" >/dev/null; sleep 1
check "OSC 777 marks unread" "$($CLI list | sed -n 2p)" "● 1"
VMUX_PANE_ID=$P $CLI notify "Build" "done" >/dev/null
check "CLI notify (same pane stays 1 unread)" "$($CLI list | sed -n 2p)" "● 1"
echo '{"message":"Claude needs your permission"}' | VMUX_PANE_ID=$P $CLI claude-hook
check "claude-hook" "$($CLI list | sed -n 2p)" "● 1"
$CLI jump >/dev/null
check "jump to unread selects ws 2" "$($CLI list | sed -n 2p | cut -c3)" "*"
$CLI snapshot "$DIR/shot.png" >/dev/null
check "snapshot" "$(test -s "$DIR/shot.png" && echo yes)" yes
$CLI quit >/dev/null; sleep 0.5
kill $PID 2>/dev/null
echo "screenshot: $DIR/shot.png"
[ $fails -eq 0 ] && echo "ALL PASS" || { echo "$fails FAILED"; tail -5 "$DIR/log"; exit 1; }
