#!/bin/sh
# The landing page's plan meter picture: agents at work and the meter filling up, in an off-screen jmux.
# Usage: scripts/shot-plan.sh <out.png>
set -e
cd "$(dirname "$0")/.."
OUT=${1:?out.png}
H=$(cd "$(mktemp -d /tmp/jmuxplan.XXXX)" && pwd -P)
mkdir -p "$H/qa" "$H/.config/ghostty"
unset JMUX_PANE_ID JMUX_WORKSPACE_ID
export JMUX_QA=1 JMUX_HOME="$H" JMUX_QA_DIR="$H/qa" JMUX_SOCKET="$H/qa/jmux.sock" XDG_CONFIG_HOME="$H/.config" CODEX_HOME="$H/codex" JMUX_APPEARANCE=dark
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
printf " ${g}●${r} Read ${c}src/billing/invoices.ts${r} ${d}(164 lines)${r}\n"
printf " ${g}●${r} Edit ${c}src/billing/invoices.ts${r}\n"
printf "   ${d}⎿${r}  ${g}+31${r} ${d}−9${r}  a cursor instead of an offset\n"
printf " ${g}●${r} Bash ${c}npm test -- billing${r}\n"
printf "   ${d}⎿${r}  ${g}✓ 28 passed${r} ${d}(1.7s)${r}\n\n"
printf " ${y}✻${r} Updating the API docs… ${d}(esc to interrupt)${r}\n"
sleep 100000
A
"${JMUX_APP:-build/jmux.app}/Contents/MacOS/jmux" >"$H/log" 2>&1 & PID=$!
trap '$CLI quit >/dev/null 2>&1; kill $PID 2>/dev/null; wait $PID 2>/dev/null; rm -rf "$H"' EXIT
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
use "$A" a 3.8 58 41; use "$B" b 1.9 77 43
CX="$H/codex/sessions/$(date +%Y/%m/%d)"; mkdir -p "$CX"   # Codex's half comes from its session files
printf '{"timestamp":"%s","type":"event_msg","payload":{"type":"token_count","rate_limits":{"limit_id":"codex","primary":{"used_percent":34,"window_minutes":300,"resets_at":%s},"secondary":{"used_percent":52,"window_minutes":10080,"resets_at":%s}}}}\n' \
  "$(date -u +%Y-%m-%dT%H:%M:%S.000Z)" $((NOW + 9000)) $((NOW + 200000)) > "$CX/rollout-demo.jsonl"
$CLI usage tick >/dev/null
$CLI agent working "$A" >/dev/null; $CLI status "Updating the API docs" "$A" >/dev/null
$CLI agent working "$B" >/dev/null; $CLI status "Fixing the coupon field" "$B" >/dev/null
$CLI agent idle "$C" >/dev/null
$CLI select 1 >/dev/null; sleep 5
$CLI snapshot "$OUT" >/dev/null
