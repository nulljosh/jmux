#!/bin/sh
# Marketing screenshots: stages a realistic scene in an off-screen vmux with a throwaway home, then captures it.
# Usage: scripts/shots.sh <out-dir>
set -e
cd "$(dirname "$0")/.."
OUT=$(cd "${1:?out dir}" && pwd)
APP=build/vmux.app/Contents/MacOS/vmux
H=$(cd "$(mktemp -d /tmp/vmuxdemo.XXXX)" && pwd -P)   # resolved, so prompts report the same path
mkdir -p "$H/qa" "$H/code" "$H/.config/ghostty"
export VMUX_QA=1 VMUX_HOME="$H" VMUX_QA_DIR="$H/qa" VMUX_SOCKET="$H/qa/vmux.sock" XDG_CONFIG_HOME="$H/.config"
printf '#!/bin/sh\necho '"'"'{"number":42,"state":"OPEN","isDraft":false}'"'"'\n' > "$H/gh"; chmod +x "$H/gh"; export VMUX_GH="$H/gh"
cat > "$H/.zshrc" <<'Z'
PROMPT='%F{8}%1~%f %F{blue}❯%f '
Z
CLI=bin/vmux
mkrepo() { git init -q -b main "$H/code/$1"; git -C "$H/code/$1" -c user.name=demo -c user.email=demo@example.invalid commit -q --allow-empty -m init; }
for r in acme-api acme-web docs; do mkrepo $r; done
git -C "$H/code/acme-api" checkout -q -b feat/token-refresh; touch "$H/code/acme-api/refresh.ts"

# Scene scripts (each clears, prints, then keeps running so the pane reads as busy)
cat > "$H/agent.sh" <<'S'
printf '\033]2;agent\007'; clear
d='\033[2m'; b='\033[1m'; g='\033[32m'; c='\033[36m'; y='\033[33m'; r='\033[0m'
printf "\n ${y}✻${r} ${b}Refresh tokens expire mid-request${r}\n\n"
printf " ${g}●${r} Read ${c}src/auth/session.ts${r} ${d}(212 lines)${r}\n"
printf " ${g}●${r} Read ${c}src/auth/refresh.ts${r} ${d}(88 lines)${r}\n"
printf " ${g}●${r} Edit ${c}src/auth/refresh.ts${r}\n"
printf "   ${d}⎿${r}  ${g}+18${r} ${d}−6${r}  retry once with a fresh token before failing\n"
printf " ${g}●${r} Bash ${c}npm test -- auth${r}\n"
printf "   ${d}⎿${r}  ${g}✓ 46 passed${r} ${d}(2.1s)${r}\n"
printf " ${g}●${r} Edit ${c}src/auth/session.ts${r}\n"
printf "   ${d}⎿${r}  ${g}+4${r} ${d}−1${r}  drop queued requests on sign-out\n\n"
printf " ${b}Run the full suite before opening the PR?${r}  ${d}(y/n)${r} "
sleep 100000
S
cat > "$H/diff.sh" <<'S'
printf '\033]2;git\007'; clear
d='\033[2m'; g='\033[32m'; rd='\033[31m'; r='\033[0m'
printf "\033[90macme-api\033[0m \033[34m❯\033[0m git diff --stat\n"
printf " src/auth/refresh.ts | 24 ${g}+++++++++++++++++${rd}-------${r}\n"
printf " src/auth/session.ts |  5 ${g}++++${rd}-${r}\n"
printf " 2 files changed, 22 insertions(+), 7 deletions(-)\n"
sleep 100000
S
cat > "$H/tests.sh" <<'S'
printf '\033]2;npm test\007'; clear
g='\033[42;30m'; d='\033[2m'; b='\033[1m'; r='\033[0m'
printf "\033[90macme-api\033[0m \033[34m❯\033[0m npm test -- --watch\n\n"
printf " ${g} PASS ${r} src/auth/refresh.test.ts\n"
printf " ${g} PASS ${r} src/auth/session.test.ts\n"
printf " ${g} PASS ${r} src/billing/invoice.test.ts\n\n"
printf " ${b}Tests:${r}  46 passed, 46 total\n ${d}Watching for file changes…${r}\n"
sleep 100000
S
cat > "$H/server.sh" <<'S'
printf '\033]2;npm run dev\007'; clear
nc -lk 3000 >/dev/null 2>&1 &
printf "\033[90macme-web\033[0m \033[34m❯\033[0m npm run dev\n\n  \033[32m➜\033[0m  Local:   http://localhost:3000/\n  \033[32m➜\033[0m  ready in 412 ms\n"
wait
S
cat > "$H/vite.sh" <<'S'
printf '\033]2;storybook\007'
nc -lk 5173 >/dev/null 2>&1 &
wait
S

"$APP" >"$H/log" 2>&1 & PID=$!
i=0; until $CLI ping 2>/dev/null | grep -q pong || [ $i -gt 60 ]; do sleep 0.1; i=$((i+1)); done

# Workspace 1 (from launch): the agent at work, split three ways
$CLI rename "auth refactor" >/dev/null
$CLI send "cd ~/code/acme-api\n" >/dev/null; sleep 0.6; $CLI send "sh ~/agent.sh\n" >/dev/null
$CLI split right >/dev/null
$CLI send "sh ~/diff.sh\n" >/dev/null
$CLI split down >/dev/null
$CLI send "sh ~/tests.sh\n" >/dev/null
TOPRIGHT=$(printf 'panes\n' | nc -U "$VMUX_SOCKET" | sed -n 2p)
# Workspace 2: a dev server with a listening port
$CLI new "$H/code/acme-web" "web" --cmd "sh ~/server.sh" >/dev/null
# Workspace 3: an agent that wants permission
$CLI new "$H/code/docs" "docs agent" --cmd "clear" >/dev/null
DOCS=$(printf 'panes\n' | nc -U "$VMUX_SOCKET" | head -1)
# Workspace 4: a finished build
$CLI new "$H/code/acme-web" "storybook" --cmd "sh ~/vite.sh" >/dev/null
SB=$(printf 'panes\n' | nc -U "$VMUX_SOCKET" | head -1)

$CLI select 1 >/dev/null
$CLI key '[' cmd >/dev/null; $CLI key '[' cmd >/dev/null   # focus the agent pane
sleep 5.5   # ports scan + git
VMUX_PANE_ID=$SB $CLI notify "storybook" "Build finished in 42s" >/dev/null
$CLI clear >/dev/null    # read: shows as a grey status line
VMUX_PANE_ID=$DOCS $CLI notify "Claude Code" "Claude needs your permission to run ./scripts/publish.sh" >/dev/null
VMUX_PANE_ID=$TOPRIGHT $CLI notify "git" "2 files changed" >/dev/null
sleep 1
$CLI snapshot "$OUT/hero.png" >/dev/null

# Palette over the same scene
$CLI palette "spl" >/dev/null; sleep 0.4
$CLI palette-snapshot "$OUT/palette.png" >/dev/null
$CLI palette-close >/dev/null

$CLI quit >/dev/null; sleep 0.5; kill $PID 2>/dev/null || true
pkill -f "nc -lk 3000" 2>/dev/null || true; pkill -f "nc -lk 5173" 2>/dev/null || true
rm -rf "$H"
ls -la "$OUT"
