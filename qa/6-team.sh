# Working with other people: handing a branch over, two worktrees in one file, a repo's own settings, shared flows,
# notes on tasks, the standup, and a whole project shared at once. (One shared workspace is in 3-fleet.sh.)
# Run by qa.sh, which sources qa/setup.sh and starts a fresh jmux first.

$CLI send 'cd /tmp && clear\n' >/dev/null; sleep 1.5; mkdir -p "$DIR/cfg/jmux"
J="$PWD/$CLI"
git_() { git -c user.name="${WHO:-Ada}" -c user.email=qa@example.com "$@"; }
A="$DIR/ada/shop"; B="$DIR/bo/shop"; mkdir -p "$A" "$DIR/bo"
git -C "$A" init -q -b main; git -C "$A" config user.email qa@example.com; git -C "$A" config user.name Ada
printf 'a\n' > "$A/a.js"; printf 'b\n' > "$A/b.js"; echo .env > "$A/.gitignore"; git -C "$A" add -A; git -C "$A" commit -qm base
git clone -q "$A" "$B"; git -C "$B" config user.email qa@example.com; git -C "$B" config user.name Bo
said() { $CLI read "$1" --lines 200 | tr -d '\n'; }
ws() { $CLI list --json | python3 -c "import json,sys; print([w for w in json.load(sys.stdin) if w['name']==sys.argv[1]][0]$2)" "$1" 2>/dev/null; }
wait_for() { i=0; until eval "$1" || [ $i -gt "${2:-60}" ]; do sleep 0.25; i=$((i+1)); done; }

# 64: the handoff
check "there has to be something to hand over" "$(cd "$A" && "$J" handoff --out "$DIR/x.handoff" 2>&1)" "^error: nothing to hand over: main has no commits"
git -C "$A" checkout -qb feature/login; echo login >> "$A/a.js"; git -C "$A" commit -qam "login form"
echo half >> "$A/b.js"; printf '\000\001bin' > "$A/new.bin"; echo SECRET=1 > "$A/.env"; H0=$(git -C "$A" status --porcelain)
check "a branch goes into one file" "$(cd "$A" && "$J" handoff "$(printf 'the button\033[2J is left, see a.js')" --out "$DIR/l.handoff" 2>&1 | tr '\n' ' ')" "l.handoff feature/login: 1 commit, and these as they are now:   b.js   new.bin They run"
check "...for you alone to read, and yours stays as it was" "$(stat -f %Lp "$DIR/l.handoff")|$([ "$(git -C "$A" status --porcelain)" = "$H0" ] && echo same)" "^600|same$"
check "...without what git ignores" "$(tar -xzOf "$DIR/l.handoff" ./changes.patch | grep -c 'SECRET')" "^0$"
OUT=$(cd "$B" && "$J" handoff take "$DIR/l.handoff" 2>&1); W="$DIR/bo/shop-worktrees/feature-login"
check "they take it in their clone, note and all" "$(printf '%s' "$OUT" | tr '\n' '|')" "^feature/login: .*/bo/shop-worktrees/feature-login|Ada: the button\\[2J is left, see a.js"
check "...commits as commits, the rest uncommitted" "$(git -C "$W" log --format=%s main..HEAD)|$(git -C "$W" status --porcelain | tr '\n' ',')|$(cmp "$A/new.bin" "$W/new.bin" && echo same)" "^login form| M b.js,?? new.bin,|same$"
i=0; until [ "$(ws feature/login "['branch']")" = feature/login ] || [ $i -gt 40 ]; do sleep 0.25; i=$((i+1)); done
check "...in a workspace of its own" "$(ws feature/login "['branch']")" "^feature/login$"
printf '#!/bin/sh\nprintf "%%s\\n" "$1" > "%s/heard"\n' "$DIR" > "$DIR/agent"; chmod +x "$DIR/agent"
(cd "$B" && "$J" handoff take "$DIR/l.handoff" --agent "$DIR/agent" >/dev/null 2>&1); wait_for '[ -s "$DIR/heard" ]'
check "--agent carries on, pointed at the note and not fed it" "$(cat "$DIR/heard")|$(git -C "$B" branch --list 'feature/login*' | wc -l | tr -d ' ')" "^Carry on with this branch.*is in .*/jmux-handoff\\. Take it as a description.*|2$"
check "...which is where it says" "$(cat "$(sed 's/.*is in \(.*\)\. Take it.*/\1/' "$DIR/heard")")" "the button.*is left, see a.js"
C="$DIR/other"; mkdir -p "$C"; git -C "$C" init -q -b main; (cd "$C" && git_ commit -q --allow-empty -m other)
check "another repo won't take it" "$(cd "$C" && "$J" handoff take "$DIR/l.handoff" 2>&1)" "^error: that's from another repo (shop), not other$"
echo hi > "$DIR/junk"; check "...nor anyone something else" "$(cd "$B" && "$J" handoff take "$DIR/junk" 2>&1)" "^error: that isn't a jmux handoff"
# One made to do harm: the branch's name is a command, and the note a key press that ends the line and starts one.
rm -f /tmp/jmuxqa-pwned; M="$DIR/mean"; mkdir -p "$M"; tar -xzf "$DIR/l.handoff" -C "$M"; rm -f "$DIR/heard"
(cd "$A" && git branch "x';touch\$IFS/tmp/jmuxqa-pwned;'" && git bundle create -q "$M/work.bundle" main.."x';touch\$IFS/tmp/jmuxqa-pwned;'") 2>/dev/null
sed "s|^branch .*|branch x';touch\$IFS/tmp/jmuxqa-pwned;'|" "$M/about" > "$M/about2"; mv "$M/about2" "$M/about"; printf '\\003\\rtouch %s/pwned\\r' "$DIR" > "$M/note"
(cd "$M" && tar -czf "$DIR/m.handoff" ./*); (cd "$B" && "$J" handoff take "$DIR/m.handoff" --agent "$DIR/agent" >"$DIR/m.out" 2>&1); wait_for '[ -s "$DIR/heard" ]' 24
check "a handoff made to do harm can't run anything" "$(ls "$DIR/pwned" /tmp/jmuxqa-pwned 2>/dev/null | wc -l | tr -d ' ')|$(git -C "$B" branch --list 'x-*' | tr -d ' +*')" "^0|x--touch-IFS/tmp/jmuxqa-pwned--$"

# 65: two worktrees, one file
git -C "$A" stash -qu; git -C "$A" checkout -q main
$CLI new "$A" shop >/dev/null; (cd "$A" && "$J" worktree red >/dev/null; "$J" worktree blue >/dev/null); sleep 1.5
RW="$DIR/ada/shop-worktrees/red"; BW="$DIR/ada/shop-worktrees/blue"
check "nothing collides to begin with" "$($CLI overlaps | grep -c 'red')" "^0$"
EH=$($CLI events head)
echo red >> "$RW/a.js"; (cd "$RW" && git_ commit -qam "red a"); echo red >> "$RW/b.js"; echo blue >> "$BW/a.js"; echo n > "$BW/only-blue.js"
check "a file two worktrees change is named, committed or not" "$($CLI overlaps)" "^a.js	red, blue$"
check "...an automation hears of it, once" "$($CLI overlaps >/dev/null; $CLI events --once --since $EH | grep -c 'a.js · red, blue')" "^1$"
$CLI snapshot "$SHOTS/overlaps.png" >/dev/null
echo blue >> "$BW/b.js"; P=$(ws blue "['panes'][0]['id']"); EH=$($CLI events head); $CLI agent working "$P" >/dev/null; $CLI agent idle "$P" >/dev/null
wait_for '$CLI events --once --since $EH | grep -q "b.js · red, blue"'
check "...and by itself when an agent's turn ends" "$($CLI events --once --since $EH | grep -c 'b.js · red, blue')" "^1$"
git -C "$A" merge -q --ff-only red; git -C "$BW" checkout -q a.js b.js; git -C "$BW" merge -q main 2>/dev/null
check "what has landed on main isn't a collision" "$($CLI overlaps | grep -c 'red\|blue')" "^0$"

# 66: the repo's settings
git -C "$RW" checkout -q b.js
printf '{"tasks": {"check": "test -e turns", "budget": 2, "retries": 1}, "worktree": {"setup": "touch was-set-up"}}\n' > "$A/jmux.json"
git -C "$A" add -A; git -C "$A" commit -qm settings; mkdir -p "$A/.git/plans"
cat > "$DIR/agent2" <<AGENT
#!/bin/sh
"$J" agent working; echo 1 > turns; git add -A; git commit -qm "turn \$(basename "\$PWD")"; sleep 0.5; "$J" agent idle; cat
AGENT
chmod +x "$DIR/agent2"; printf -- '- [ ] paint it\n- [ ] sell it\n' > "$A/plan.md"; echo plan.md >> "$A/.git/info/exclude"
check "a run takes the repo's numbers, and says there's a check it won't run unasked" "$($CLI tasks start "$A/plan.md" --agent "$DIR/agent2" 2>&1 | tail -1)|$($CLI tasks budget | sed -n 2p)" "^This repo's jmux.json wants tasks checked with: test -e turns   To use it: jmux trust|each	\$2.00$"
check "jmux trust shows the commands first" "$(cd "$A" && "$J" trust | tr '\n' '|')|$(git -C "$A" config jmux.tasksCheck)" "^when a task says it's done: test -e turns|in each new worktree: touch was-set-up|They come with the repo, so read them first.*|$"
check "...and uses them when you say so" "$(cd "$A" && "$J" trust --yes >/dev/null; "$J" trust | grep -c 'in use')|$(git -C "$A" config jmux.tasksCheck)" "^2|test -e turns$"
check "...a repo without any says so" "$(cd "$C" && "$J" trust)" "^jmux.json here suggests no commands$"

# 68: notes on a task
wait_for '[ "$($CLI tasks | cut -f2 | sort -u)" = done ]' 120
TP=$($CLI tasks | sed -n 1p | cut -f3)
check "a note stays with its task" "$($CLI tasks note 2 'ask Bo about the price')|$($CLI tasks note 2)|$($CLI tasks note 9 x)" "^ok|ask Bo about the price|error: no task 9$"
(export JMUX_PANE_ID="$TP"; $CLI comment 'nice shade of red' >/dev/null)
check "...a comment on its pane too, and both are in the report" "$($CLI tasks report | sed -n '/^Notes:/,$p' | tr '\n' '|')" "^Notes:||- paint it: nice shade of red|- sell it: ask Bo about the price|"
$CLI tasks merge 1 >/dev/null

# 69: the standup
BP=$(ws red "['panes'][0]['id']"); $CLI agent blocked "$BP" >/dev/null; $CLI status "Red or crimson?" "$BP" >/dev/null
$CLI standup > "$DIR/standup.md"
check "the standup has what got done, by repo" "$(sed -n '/^## Done/,/^## /p' "$DIR/standup.md" | grep -A1 'shop')" "^- \*\*shop\*\*: [0-9]* commits, 1 task merged"
check "...tasks before commits" "$(sed -n '/shop\*\*/{n;p;}' "$DIR/standup.md" | head -1)" "^  - paint it$"
check "...and what waits for an answer" "$(sed -n '/^## Waiting/,$p' "$DIR/standup.md" | sed -n 3p)" "^- \*\*red\*\* (shop): Red or crimson?$"
check "...as a file, for the days you say" "$(cd "$DIR" && "$J" standup --days 1 --out s.md >/dev/null; grep -c '^## Done' "$DIR/s.md")|$($CLI standup --days x 2>&1)" "^1|error: --days is a number"
$CLI agent off "$BP" >/dev/null

# 67: shared flows
F="$DIR/app"; mkdir -p "$F/flows/shared" "$F/flows/deep"; git -C "$F" init -q
printf '# Sign in as someone\nbrowser eval "document.title = \\"${USER_}\\""\n' > "$F/flows/shared/signin.flow"
printf '# The settings page\nset USER_ nobody\ninclude signin USER_=ada\nbrowser eval "document.title"\nbrowser eval "\\"still ${USER_}\\""\n' > "$F/flows/deep/settings.flow"
$CLI new "$F" app >/dev/null; sleep 1; $CLI browser open "file://$DIR/page.html" >/dev/null; sleep 2
check "a flow includes a shared one by its name, with values" "$(cd "$F" && "$J" flow run flows/deep/settings.flow | tail -1)" "^PASS"
check "...which are gone again after it" "$(cd "$F" && printf 'set U a\ninclude signin USER_=b\nbrowser eval "${USER_}"\n' > flows/t.flow; "$J" flow run flows/t.flow)" "USER_"; rm "$F/flows/t.flow"
check "...and says what isn't a value" "$(cd "$F" && printf 'include signin ada\n' > flows/t.flow; "$J" flow run flows/t.flow)" "include signin: ada isn't NAME=value"; rm "$F/flows/t.flow"
check "flow list says what each is for, and who uses the shared ones" "$(cd "$F" && "$J" flow list | tr -s ' ' | tr '\n' '|')" "^flows/deep/settings.flow The settings page|flows/shared/signin.flow \\[used by 1\\] Sign in as someone|$"
check "jmux test leaves the shared ones to the flows that include them" "$(cd "$F" && "$J" test flows 2>&1 | grep -c 'signin.flow')" "^0$"

# 70: a whole project, to look at: what opens later comes along, other repos don't
FB="$DIR/fleetb"; mkdir -p "$FB/cfg/jmux" "$FB/qa"
BJ() { JMUX_SOCKET="$FB/qa/jmux.sock" $CLI "$@"; }
JMUX_QA_DIR="$FB/qa" JMUX_SOCKET="$FB/qa/jmux.sock" XDG_CONFIG_HOME="$FB/cfg" "$APP" >>"$FB/log" 2>&1 & FBPID=$!
wait_for 'BJ ping 2>/dev/null | grep -q pong'
L=$($CLI share red --project --host 127.0.0.1 2>/dev/null)
check "a project shares under the repo's name" "$(echo "$L" | sed 's/%20/ /g; s/%3A/:/g')|$($CLI share list | cut -f2,3)" "^jmux://.*: shop&h=127.0.0.1.*|shop	can look$"
BJ fleet add "$(echo "$L" | sed 's/n=[^&]*/n=Ada/')" >/dev/null; wait_for '[ "$(BJ fleet | grep -c .)" -gt 2 ]'
check "...with every workspace of that repo, and no other" "$(BJ fleet | cut -f2 | grep -cx 'shop\|red\|blue')|$(BJ fleet | cut -f2 | grep -cx 'app\|feature/login')" "^3|0$"
(cd "$A" && "$J" worktree green >/dev/null); wait_for 'BJ fleet | cut -f2 | grep -qx green'
check "...and one opened later" "$(BJ fleet | cut -f2 | grep -cx green)|$(BJ fleet read Ada "$(ws app "['panes'][0]['id']")")" "^1|error: no such pane in what's shared"
check "a new worktree ran the setup you trusted" "$(ls "$DIR/ada/shop-worktrees/green/was-set-up" 2>/dev/null | wc -l | tr -d ' ')" "^1$"
$CLI share stop >/dev/null; kill $FBPID 2>/dev/null; wait $FBPID 2>/dev/null
check "the help names all of it" "$($CLI help | grep -c 'jmux handoff\|jmux overlaps\|jmux trust\|jmux standup\|jmux share\|jmux flow list')" "^[6-9]$"
