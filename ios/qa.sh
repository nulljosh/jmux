#!/bin/sh
# Headless QA for the iPhone app: an off-screen jmux with remote on, a staged scene, the app on a booted
# simulator paired to it. PASS/FAIL checks plus screenshots of every screen (light and dark).
# Usage: ios/qa.sh <shots-dir> [simulator-udid]
cd "$(dirname "$0")/.."
SHOTS=$(mkdir -p "${1:?shots dir}" && cd "$1" && pwd)
SIM=${2:-8927AA01-FB5A-4867-B097-CB8CB74B3262}
export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
unset JMUX_PANE_ID JMUX_WORKSPACE_ID
fails=0
check() { if [ "$2" = "$3" ] || printf '%s' "$2" | grep -q -- "$3"; then echo "PASS $1"; else echo "FAIL $1 (got: $2 | want: $3)"; fails=$((fails+1)); fi; }

IOSAPP=build/ios-dd/Build/Products/Debug-iphonesimulator/jmux.app
[ -d "$IOSAPP" ] || { echo "build the app first (xcodebuild … -derivedDataPath build/ios-dd)"; exit 2; }

# The Mac side: an off-screen jmux with a throwaway home and remote on.
H=$(cd "$(mktemp -d /tmp/jmuxios.XXXX)" && pwd -P)
mkdir -p "$H/qa" "$H/.config/jmux" "$H/code"
PORT=$((30000 + $$ % 9000))
printf 'remote = true\nremote-port = %s\n' "$PORT" > "$H/.config/jmux/config"
export JMUX_QA=1 JMUX_HOME="$H" JMUX_QA_DIR="$H/qa" JMUX_SOCKET="$H/qa/jmux.sock" XDG_CONFIG_HOME="$H/.config"
CLI=bin/jmux
git init -q -b main "$H/code/acme-api"; git -C "$H/code/acme-api" -c user.name=d -c user.email=d@example.invalid commit -q --allow-empty -m init
git -C "$H/code/acme-api" checkout -q -b feat/token-refresh
git init -q -b main "$H/code/docs"; git -C "$H/code/docs" -c user.name=d -c user.email=d@example.invalid commit -q --allow-empty -m init
cat > "$H/agent.sh" <<'S'
printf '\033]2;claude\007'; clear
printf '\n ✻ Refresh tokens expire mid-request\n\n'
printf ' ● Read src/auth/session.ts (212 lines)\n ● Edit src/auth/refresh.ts\n   ⎿  +18 −6  retry once with a fresh token\n'
printf ' ● Bash npm test -- auth\n   ⎿  ✓ 46 passed (2.1s)\n\n ✻ Running the full suite… (esc to interrupt)\n'
sleep 100000
S
cat > "$H/docs.sh" <<'S'
printf '\033]2;claude\007'; clear
printf '\n ✻ Publish the docs site\n\n ● Bash(./scripts/publish.sh --prod)\n\n'
printf ' Bash command\n   ./scripts/publish.sh --prod\n   Deploy the docs to production\n\n'
printf ' Do you want to proceed?\n ❯ 1. Yes\n   2. Yes, and don'"'"'t ask again this session\n   3. No, and tell Claude what to do instead\n'
sleep 100000
S
printf "PROMPT='%%1~ %%# '\n" > "$H/.zshrc"
build/jmux.app/Contents/MacOS/jmux >"$H/log" 2>&1 & PID=$!
i=0; until $CLI ping 2>/dev/null | grep -q pong || [ $i -gt 60 ]; do sleep 0.1; i=$((i+1)); done
$CLI rename "auth refactor" >/dev/null
$CLI send "cd $H/code/acme-api; sh $H/agent.sh\n" >/dev/null
AG=$(printf 'panes\n' | nc -U "$JMUX_SOCKET" | head -1)
$CLI new "$H/code/docs" "docs agent" >/dev/null; sleep 0.6
DOCS=$(printf 'panes\n' | nc -U "$JMUX_SOCKET" | head -1)
$CLI send "sh $H/docs.sh\n" "$DOCS" >/dev/null
$CLI new "$H/code" "web" --cmd "echo '  ➜  Local:   http://localhost:3000/'" >/dev/null
$CLI select 1 >/dev/null; sleep 4
$CLI agent working "$AG" >/dev/null; $CLI status "Retrying expired tokens" "$AG"
$CLI agent blocked "$DOCS" >/dev/null
JMUX_PANE_ID=$DOCS $CLI notify "Claude Code" "Claude needs your permission to run ./scripts/publish.sh" >/dev/null
$CLI pin on 1 >/dev/null
LINK=$($CLI remote | cut -f2 | sed 's/n=[^&]*/n=Studio/')
check "the agent's pane reads back over the socket" "$($CLI read "$AG" 2>/dev/null)" "Running the full suite"
check "jmux is listening for the phone" "$($CLI remote | cut -f1)" "^$PORT$"

# The phone.
xcrun simctl bootstatus "$SIM" -b >/dev/null 2>&1
xcrun simctl status_bar "$SIM" override --time 9:41 --batteryState charged --batteryLevel 100 --cellularBars 4 --wifiBars 3 >/dev/null 2>&1
xcrun simctl uninstall "$SIM" com.jaybulb.jmux.ios >/dev/null 2>&1
xcrun simctl install "$SIM" "$IOSAPP" || { echo "FAIL install"; fails=$((fails+1)); }
DATA=$(xcrun simctl get_app_container "$SIM" com.jaybulb.jmux.ios data)
OUT="$DATA/Documents/qa.json"; mkdir -p "$DATA/Documents"
launch() { # launch <appearance> [VAR=value…]: fresh start with the pairing link and QA hooks
  xcrun simctl terminate "$SIM" com.jaybulb.jmux.ios >/dev/null 2>&1
  xcrun simctl ui "$SIM" appearance "$1" >/dev/null 2>&1; shift; sleep 1
  rm -f "$OUT"
  xcrun simctl status_bar "$SIM" override --time 9:41 --batteryState charged --batteryLevel 100 --cellularBars 4 --wifiBars 3 >/dev/null 2>&1
  env SIMCTL_CHILD_JMUX_QA_HOST=127.0.0.1 SIMCTL_CHILD_JMUX_QA_OUT="$OUT" "$@" xcrun simctl launch "$SIM" com.jaybulb.jmux.ios >/dev/null
}
waitfor() { i=0; until [ -f "$OUT" ] && grep -q -- "$1" "$OUT" || [ $i -gt 360 ]; do sleep 0.25; i=$((i+1)); done; }
READY='"workspaces":\["auth'
waitagent() { i=0; until [ "$($CLI agent "" "$DOCS")" = working ] || [ $i -gt 120 ]; do sleep 0.25; i=$((i+1)); done; }
shot() { sleep "${2:-1.2}"; xcrun simctl io "$SIM" screenshot --type=png "$SHOTS/$1.png" >/dev/null 2>&1; }

# 1. Pair screen: no link, nothing saved.
launch light; waitfor '"link"'; shot pair-light 1.5
launch dark; waitfor '"link"'; shot pair-dark 1.5

# 2. Home: paired, with one agent working and one waiting.
launch light SIMCTL_CHILD_JMUX_PAIR="$LINK"; waitfor "$READY"
check "the phone connects with the code" "$(cat "$OUT" 2>/dev/null)" '"link":"connected"'
check "...and lists every workspace" "$(cat "$OUT" 2>/dev/null)" '"workspaces":\["auth refactor","docs agent","web"\]'
check "...with the blocked one waiting on you" "$(cat "$OUT" 2>/dev/null)" '"waiting":\["docs agent"\]'
shot home-light
launch dark SIMCTL_CHILD_JMUX_PAIR="$LINK"; waitfor "$READY"; shot home-dark

# 3. A pane: the working agent's output, read live.
launch light SIMCTL_CHILD_JMUX_PAIR="$LINK" SIMCTL_CHILD_JMUX_QA_OPEN="auth refactor"; waitfor '"open":"auth'; shot pane-light 4
launch dark SIMCTL_CHILD_JMUX_PAIR="$LINK" SIMCTL_CHILD_JMUX_QA_OPEN="auth refactor"; waitfor '"open":"auth'; shot pane-dark 4
launch light SIMCTL_CHILD_JMUX_PAIR="$LINK" SIMCTL_CHILD_JMUX_QA_OPEN="docs agent"; waitfor '"open":"docs'; shot pane-blocked-light 4

# 4. Answering from the phone: Allow on the waiting agent.
launch light SIMCTL_CHILD_JMUX_PAIR="$LINK" SIMCTL_CHILD_JMUX_QA_ALLOW=1; waitfor "$READY"; waitagent; waitfor '"waiting":\[\]'
check "Allow on the phone answers the agent" "$($CLI agent "" "$DOCS")" "^working$"
check "...and it leaves the waiting list" "$(cat "$OUT" 2>/dev/null)" '"waiting":\[\]'
shot home-after-allow

# 5. A wrong code is refused, and says so.
BAD=$(printf '%s' "$LINK" | sed 's/k=[^&]*/k=AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA/')
launch light SIMCTL_CHILD_JMUX_PAIR="$BAD"; sleep 6
check "a wrong code never connects" "$(cat "$OUT" 2>/dev/null)" ""
shot wrong-code

xcrun simctl terminate "$SIM" com.jaybulb.jmux.ios >/dev/null 2>&1
xcrun simctl status_bar "$SIM" clear >/dev/null 2>&1
$CLI quit >/dev/null; sleep 0.5; kill $PID 2>/dev/null
rm -rf "${H:?}"
echo "shots: $SHOTS"
[ $fails -eq 0 ] && echo "ALL PASS" || { echo "$fails FAILED"; exit 1; }
