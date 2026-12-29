#!/bin/sh
# The landing page's plan meter picture and loop: agents at work and the meter filling up, in an off-screen jmux.
# Writes <out>.png and <out>.mp4, plus -phone crops of both (just the sidebar, legible on a phone).
# Usage: scripts/shot-plan.sh <out.png>
set -e
cd "$(dirname "$0")/.."
OUT=${1:?out.png}
H=$(cd "$(mktemp -d /tmp/jmuxplan.XXXX)" && pwd -P)
mkdir -p "$H/qa" "$H/.config/ghostty"
unset JMUX_PANE_ID JMUX_WORKSPACE_ID
export JMUX_QA=1 JMUX_HOME="$H" JMUX_QA_DIR="$H/qa" JMUX_SOCKET="$H/qa/jmux.sock" XDG_CONFIG_HOME="$H/.config" CODEX_HOME="$H/codex" JMUX_APPEARANCE=dark JMUX_QA_2X=1
grep -E '^[[:space:]]*theme[[:space:]]*=' "$HOME/.config/ghostty/config" 2>/dev/null | tail -1 > "$H/.config/ghostty/config" || true
printf '#!/bin/sh\nexit 1\n' > "$H/gh"; chmod +x "$H/gh"; export JMUX_GH="$H/gh"
printf "PROMPT='%%F{8}%%1~%%f %%F{blue}❯%%f '\n" > "$H/.zshrc"
CLI=bin/jmux
for r in acme-api acme-web docs; do
  git init -q -b main "$H/code/$r"; git -C "$H/code/$r" -c user.name=demo -c user.email=demo@example.invalid commit -q --allow-empty -m init
done
cat > "$H/agent.sh" <<'A'
printf '\033]2;claude\007'; clear
d='\033[2m'; b='\033[1m'; g='\033[32m'; c='\033[36m'; y='\033[33m'; r='\033[0m'
printf "\n ${y}✻${r} ${b}Page the invoices endpoint${r}\n\n"
# Wait for the recording to start (or a minute), then work line by line.
i=0; until [ -e "$HOME/go" ] || [ $i -gt 600 ]; do sleep 0.1; i=$((i+1)); done
p() { sleep 0.7; printf "$1"; }
p " ${g}●${r} Read ${c}src/billing/invoices.ts${r} ${d}(164 lines)${r}\n"
p " ${g}●${r} Edit ${c}src/billing/invoices.ts${r}\n"
p "   ${d}⎿${r}  ${g}+31${r} ${d}−9${r}  a cursor instead of an offset\n"
p " ${g}●${r} Bash ${c}npm test -- billing${r}\n"
p "   ${d}⎿${r}  ${g}✓ 28 passed${r} ${d}(1.7s)${r}\n\n"
p " ${y}✻${r} Updating the API docs… ${d}(esc to interrupt)${r}\n"
sleep 100000
A
"${JMUX_APP:-build/jmux.app}/Contents/MacOS/jmux" >"$H/log" 2>&1 & PID=$!
trap '$CLI quit >/dev/null 2>&1; kill $PID 2>/dev/null; wait $PID 2>/dev/null; rm -rf "$H"; true' EXIT
i=0; until $CLI ping 2>/dev/null | grep -q pong || [ $i -gt 60 ]; do sleep 0.1; i=$((i+1)); done
pane() { printf 'panes\n' | nc -U "$JMUX_SOCKET" | head -1; }
printf 'qa-size\t780\t480\n' | nc -U "$JMUX_SOCKET" >/dev/null   # small, so the meter is easy to read on the page
$CLI rename "invoices" >/dev/null; A=$(pane)
$CLI send "cd ~/code/acme-api\n" >/dev/null; sleep 0.8; $CLI send "sh ~/agent.sh\n" >/dev/null
$CLI new "$H/code/acme-web" "checkout" --cmd clear >/dev/null; B=$(pane)
$CLI new "$H/code/docs" "docs" --cmd clear >/dev/null; C=$(pane)
NOW=$(date +%s)
use() { # pane, session, its spend, 5h %, 7d %
  printf '{"session_id":"%s","cost":{"total_cost_usd":%s,"total_duration_ms":500},"rate_limits":{"five_hour":{"used_percentage":%s,"resets_at":%s},"seven_day":{"used_percentage":%s,"resets_at":%s}}}' \
    "$2" "$3" "$4" $((NOW + 4300)) "$5" $((NOW + 300000)) | JMUX_PANE_ID=$1 $CLI statusline >/dev/null; sleep 0.4
}
use "$A" a 0 20 38; use "$B" b 0 20 38
CX="$H/codex/sessions/$(date +%Y/%m/%d)"; mkdir -p "$CX"   # Codex's half comes from its session files
printf '{"timestamp":"%s","type":"event_msg","payload":{"type":"token_count","rate_limits":{"limit_id":"codex","primary":{"used_percent":34,"window_minutes":300,"resets_at":%s},"secondary":{"used_percent":52,"window_minutes":10080,"resets_at":%s}}}}\n' \
  "$(date -u +%Y-%m-%dT%H:%M:%S.000Z)" $((NOW + 9000)) $((NOW + 200000)) > "$CX/rollout-demo.jsonl"
$CLI usage tick >/dev/null
$CLI agent working "$A" >/dev/null; $CLI status "Reading invoices.ts" "$A" >/dev/null
$CLI agent working "$B" >/dev/null; $CLI status "Fixing the coupon field" "$B" >/dev/null
$CLI agent idle "$C" >/dev/null
$CLI select 1 >/dev/null; sleep 5
# The loop: snapshots while the agents work and the meter climbs, then a video.
mkdir -p "$H/f"
( touch "$H/go"
  sleep 1; use "$A" a 1.2 34 39; $CLI status "Running the billing tests" "$A" >/dev/null
  sleep 0.8; use "$B" b 0.7 47 40
  sleep 0.8; use "$A" a 2.6 61 41
  sleep 0.8; use "$B" b 1.9 70 42
  sleep 0.8; use "$A" a 3.8 77 43; $CLI status "Updating the API docs" "$A" >/dev/null
  sleep 0.6; touch "$H/done" ) &
n=0; t0=$(python3 -c "import time;print(time.time())")
until [ -e "$H/done" ] || [ $n -ge 600 ]; do $CLI snapshot "$H/f/$(printf %04d $n).png" >/dev/null; n=$((n + 1)); done
fps=$(python3 -c "import time;print(round($n/(time.time()-$t0),2))")
video() { ffmpeg -loglevel error -y -framerate "$fps" -i "$H/f/%04d.png" -vf "tpad=stop_mode=clone:stop_duration=3,$1format=yuv420p" \
  -c:v libx264 -crf 26 -preset slow -movflags +faststart -an "$2"; }
video "" "${OUT%.png}.mp4"
video "crop=440:960:0:0," "${OUT%.png}-phone.mp4"
$CLI snapshot "$OUT" >/dev/null
ffmpeg -loglevel error -y -i "$OUT" -vf crop=440:960:0:0 "${OUT%.png}-phone.png"
echo "plan loop: $n frames at $fps fps"
