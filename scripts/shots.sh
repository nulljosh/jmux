#!/bin/sh
# Marketing screenshots: stages a realistic scene in an off-screen jmux with a throwaway home, then captures it.
# Usage: scripts/shots.sh <out-dir>
set -e
cd "$(dirname "$0")/.."
OUT=$(cd "${1:?out dir}" && pwd)
APP=build/jmux.app/Contents/MacOS/jmux
H=$(cd "$(mktemp -d /tmp/jmuxdemo.XXXX)" && pwd -P)   # resolved, so prompts report the same path
mkdir -p "$H/qa" "$H/code" "$H/.config/ghostty"
unset JMUX_PANE_ID JMUX_WORKSPACE_ID   # when run from inside jmux, these would point at the real app's panes
export JMUX_QA=1 JMUX_HOME="$H" JMUX_QA_DIR="$H/qa" JMUX_SOCKET="$H/qa/jmux.sock" XDG_CONFIG_HOME="$H/.config"
printf '#!/bin/sh\necho '"'"'{"number":42,"state":"OPEN","isDraft":false}'"'"'\n' > "$H/gh"; chmod +x "$H/gh"; export JMUX_GH="$H/gh"
cat > "$H/.zshrc" <<'Z'
PROMPT='%F{8}%1~%f %F{blue}❯%f '
Z
CLI=bin/jmux
mkrepo() { git init -q -b main "$H/code/$1"; git -C "$H/code/$1" -c user.name=demo -c user.email=demo@example.invalid commit -q --allow-empty -m init; }
for r in acme-api acme-web docs; do mkrepo $r; done
A="$H/code/acme-api"; git -C "$A" checkout -q -b feat/token-refresh; mkdir -p "$A/src/auth"
cat > "$A/src/auth/refresh.ts" <<'T'
import { Session } from "./session";

export async function withToken(session: Session, req: Request) {
  const token = session.accessToken;
  const res = await fetch(req, { headers: { Authorization: `Bearer ${token}` } });
  if (res.status === 401) {
    throw new Error("token expired");
  }
  return res;
}
T
printf 'export class Session {\n  accessToken = "";\n  signOut() {\n    this.accessToken = "";\n  }\n}\n' > "$A/src/auth/session.ts"
git -C "$A" add -A; git -C "$A" -c user.name=demo -c user.email=demo@example.invalid commit -q -m "auth: tokens"
cat > "$A/src/auth/refresh.ts" <<'T'
import { Session } from "./session";

export async function withToken(session: Session, req: Request) {
  const send = (token: string) =>
    fetch(req.clone(), { headers: { Authorization: `Bearer ${token}` } });
  let res = await send(session.accessToken);
  if (res.status === 401) {
    // Expired mid-request: refresh once, then retry with the new token.
    await session.refresh();
    res = await send(session.accessToken);
  }
  return res;
}
T
printf 'export class Session {\n  accessToken = "";\n  queued: Request[] = [];\n  async refresh() { /* … */ }\n  signOut() {\n    this.accessToken = "";\n    this.queued = [];\n  }\n}\n' > "$A/src/auth/session.ts"

# Scene scripts (each clears, prints, then keeps running so the pane reads as busy)
cat > "$H/agent.sh" <<'S'
printf '\033]2;agent\007'; clear
d='\033[2m'; b='\033[1m'; g='\033[32m'; c='\033[36m'; y='\033[33m'; r='\033[0m'
# The terminal introduces itself: a double-size banner (DECDHL), then the agent gets to work.
bl='\033[1;38;2;77;155;255m'
printf "\n\033#3 ${b}Every agent.${r} ${bl}One window.${r}\n\033#4 ${b}Every agent.${r} ${bl}One window.${r}\n"
printf "\n ${d}jmux tells you which coding agent needs you.${r}\n\n"
printf "\033[90macme-api\033[0m \033[34m❯\033[0m claude\n"
# Wait for the recording to start (or a minute), then work line by line.
i=0; until [ -e "$HOME/go" ] || [ $i -gt 600 ]; do sleep 0.1; i=$((i+1)); done
p() { sleep "${2:-0.45}"; printf "$1"; }
p "\n ${y}✻${r} ${b}Refresh tokens expire mid-request${r}\n\n"
p " ${g}●${r} Read ${c}src/auth/session.ts${r} ${d}(212 lines)${r}\n"
p " ${g}●${r} Read ${c}src/auth/refresh.ts${r} ${d}(88 lines)${r}\n"
p " ${g}●${r} Edit ${c}src/auth/refresh.ts${r}\n"
p "   ${d}⎿${r}  ${g}+18${r} ${d}−6${r}  retry once with a fresh token before failing\n"
p " ${g}●${r} Bash ${c}npm test -- auth${r}\n"
p "   ${d}⎿${r}  ${g}✓ 46 passed${r} ${d}(2.1s)${r}\n"
p " ${g}●${r} Edit ${c}src/auth/session.ts${r}\n"
p "   ${d}⎿${r}  ${g}+4${r} ${d}−1${r}  drop queued requests on sign-out\n\n"
p " ${y}✻${r} Running the full suite… ${d}(esc to interrupt)${r}"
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
AGENT=$(printf 'panes\n' | nc -U "$JMUX_SOCKET" | head -1)
$CLI review >/dev/null; sleep 1   # the agent's diff, open for comments
$CLI split down >/dev/null
$CLI send "cd ~/code/acme-api; sh ~/tests.sh\n" >/dev/null
# Workspace 2: a dev server with a listening port
$CLI new "$H/code/acme-web" "web" --cmd "sh ~/server.sh" >/dev/null
# Workspace 3: an agent that wants permission
$CLI new "$H/code/docs" "docs agent" --cmd "clear" >/dev/null
DOCS=$(printf 'panes\n' | nc -U "$JMUX_SOCKET" | head -1)
# Workspace 4: a finished build
$CLI new "$H/code/acme-web" "storybook" --cmd "sh ~/vite.sh" >/dev/null
SB=$(printf 'panes\n' | nc -U "$JMUX_SOCKET" | head -1)

$CLI select 1 >/dev/null
$CLI key '[' cmd >/dev/null; $CLI key '[' cmd >/dev/null   # focus the agent pane
sleep 5.5   # ports scan + git
JMUX_PANE_ID=$SB $CLI notify "storybook" "Build finished in 42s" >/dev/null
$CLI clear >/dev/null    # read: shows as a grey status line
$CLI agent working "$AGENT" >/dev/null
$CLI status "Retrying expired tokens" "$AGENT"
$CLI progress 0.6 "$AGENT"
$CLI agent blocked "$DOCS" >/dev/null
JMUX_PANE_ID=$DOCS $CLI notify "Claude Code" "Claude needs your permission to run ./scripts/publish.sh" >/dev/null
$CLI pin on 1 >/dev/null
$CLI group acme-web web >/dev/null; $CLI group acme-web storybook >/dev/null
sleep 1
# The hero as a loop: snapshots while the agent works, then a video (and a phone crop of the agent pane).
mkdir -p "$H/f"; n=0; t0=$(python3 -c "import time;print(time.time())")
( sleep 0.6; touch "$H/go" ) &
while [ $n -lt 400 ]; do
  $CLI snapshot "$H/f/$(printf %04d $n).png" >/dev/null; n=$((n + 1))
  [ -e "$H/go" ] && [ $(( $(date +%s) - ${t0%.*} )) -gt 9 ] && break
done
fps=$(python3 -c "import time;print(round($n/(time.time()-$t0),2))")
ffmpeg -loglevel error -y -framerate "$fps" -i "$H/f/%04d.png" -vf "tpad=stop_mode=clone:stop_duration=3,scale=1600:-2,format=yuv420p" \
  -c:v libx264 -crf 26 -preset slow -movflags +faststart -an "$OUT/hero.mp4"
ffmpeg -loglevel error -y -framerate "$fps" -i "$H/f/%04d.png" -vf "tpad=stop_mode=clone:stop_duration=3,crop=978:1456:56:442,scale=652:-2,format=yuv420p" \
  -c:v libx264 -crf 26 -preset slow -movflags +faststart -an "$OUT/hero-phone.mp4"
echo "hero loop: $n frames at $fps fps"
$CLI snapshot "$OUT/hero.png" >/dev/null
sips -c 1456 978 --cropOffset 56 442 "$OUT/hero.png" --out "$OUT/hero-phone.png" >/dev/null   # phones: just the agent pane, so the banner reads

# Palette over the same scene
$CLI palette "spl" >/dev/null; sleep 0.4
$CLI palette-snapshot "$OUT/palette.png" >/dev/null
$CLI palette-close >/dev/null

$CLI quit >/dev/null; sleep 0.5; kill $PID 2>/dev/null || true
pkill -f "nc -lk 3000" 2>/dev/null || true; pkill -f "nc -lk 5173" 2>/dev/null || true
rm -rf "$H"
ls -la "$OUT"
