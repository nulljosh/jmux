# The fleet, plugins, the side panel, plans, flow repair, config, and detach.
# Run by qa.sh, which sources qa/setup.sh and starts a fresh jmux first.

$CLI send 'cd /tmp && clear\n' >/dev/null; sleep 1.5; mkdir -p "$DIR/cfg/jmux"

# 14.0: the fleet: a second jmux plays another Mac; its agents join this sidebar, to read, allow, answer and type to
FB="$DIR/fleetb"; mkdir -p "$FB/cfg/jmux" "$FB/qa"; FPORT=$((40000 + $$ % 9000))
printf 'remote = true\nremote-port = %s\n' "$FPORT" > "$FB/cfg/jmux/config"
BJ() { JMUX_SOCKET="$FB/qa/jmux.sock" $CLI "$@"; }
bagent() { BJ list --json | python3 -c "import json,sys; print([p.get('agent','off') for w in json.load(sys.stdin) for p in w['panes'] if p['id']=='$1'][0])"; }
JMUX_QA_DIR="$FB/qa" JMUX_SOCKET="$FB/qa/jmux.sock" XDG_CONFIG_HOME="$FB/cfg" "$APP" >>"$FB/log" 2>&1 & FBPID=$!
i=0; until BJ remote 2>/dev/null | grep -q "^$FPORT" || [ $i -gt 100 ]; do sleep 0.1; i=$((i+1)); done
BA=$(BJ list --json | python3 -c "import json,sys; print(json.load(sys.stdin)[0]['panes'][0]['id'])")
BJ rename "docs agent" >/dev/null
BJ new /tmp "api tests" >/dev/null; BJ new /tmp "plain shell" >/dev/null; sleep 1
BW=$(BJ list --json | python3 -c "import json,sys; print(json.load(sys.stdin)[1]['panes'][0]['id'])")
BJ send "clear; printf 'Do you want to proceed?\\n 1. Yes\\n 2. No\\n'\\n" "$BA" >/dev/null
# The prompt coming back means "the agent left" and clears its state, so let that happen before setting one.
i=0; until BJ read "$BA" | grep -q '^ 2. No' || [ $i -gt 40 ]; do sleep 0.25; i=$((i+1)); done; sleep 1
BJ agent blocked "$BA" >/dev/null; BJ status "Run ./publish.sh --prod?" "$BA" >/dev/null
BJ agent working "$BW" >/dev/null; BJ status "Running the auth suite" "$BW" >/dev/null
LINK=$(BJ remote | cut -f2 | sed 's/n=[^&]*/n=M4%20mini/; s/h=[^&]*/h=127.0.0.1/')
EH=$($CLI events head)
check "a fleet link has to be a pairing link" "$($CLI fleet add nonsense)" "^error: that isn't a jmux pairing link"
check "another Mac joins with its pairing link" "$($CLI fleet add "$LINK")" "^added	M4 mini$"
i=0; until [ "$($CLI fleet machines | cut -f2)" = online ] || [ $i -gt 60 ]; do sleep 0.25; i=$((i+1)); done
check "...it's online, with its agents counted" "$($CLI fleet machines | cut -f1,2,4,5)" "^M4 mini	online	2	1$"
check "...and its agents join the list, the one that needs you first" "$($CLI fleet | cut -f1-3 | tr '\t\n' '|;')" "^M4 mini|docs agent|blocked;M4 mini|api tests|working;$"
check "...a plain shell on it stays out of the list" "$($CLI fleet | grep -c 'plain shell')" "^0$"
check "...the key is kept readable by you alone" "$(stat -f %Lp "$DIR/fleet.json")" "^600$"
check "a remote agent waiting on you rings here" "$($CLI events --once --since $EH | grep fleet-blocked | cut -f2,5-)" "^fleet-blocked	M4 mini · docs agent · Run ./publish.sh --prod?$"
check "its screen reads back here" "$($CLI fleet read M4 "$BA")" "Do you want to proceed?"
check "allow answers it on the other Mac" "$($CLI fleet decide M4 allow "$BA")|$(bagent "$BA")" "^ok|working$"
$CLI fleet tick >/dev/null
check "...and the list follows" "$($CLI fleet | grep 'docs agent' | cut -f3)" "^working$"
BJ agent blocked "$BA" >/dev/null
$CLI fleet tick >/dev/null
check "a reply goes to the agent as its answer" "$($CLI fleet decide M4 reply "$BA" 'use staging')" "^ok$"
sleep 0.5
check "...typed into its pane" "$(BJ read "$BA" | tr -d '\n')" "use staging"
check "a remote agent opens in its own window" "$($CLI fleet show M4 'api tests')" "^ok$"
sleep 2; $CLI snapshot "$SHOTS/fleet-pane.png" fleet >/dev/null
check "...showing its screen" "$(test -s "$SHOTS/fleet-pane.png" && echo yes)" "^yes$"
check "typing to a working agent sends the line" "$($CLI fleet send M4 "$BW" 'echo fleet-$((6*7))\r')" "^ok$"
sleep 0.8
check "...and it runs there" "$(BJ read "$BW" | grep -c '^fleet-42$')" "^1$"
BJ agent blocked "$BA" >/dev/null; $CLI fleet tick >/dev/null; sleep 0.5
$CLI snapshot "$SHOTS/fleet.png" >/dev/null

# 61 to 63: the other Mac shares one workspace: to look at and comment on, or to type in
shlink() { BJ share "$@" --host 127.0.0.1 2>/dev/null | sed 's/n=[^&]*/n=Robin/'; }
wait_for() { i=0; until eval "$1" || [ $i -gt 60 ]; do sleep 0.25; i=$((i+1)); done; }
SL=$(shlink "$BA")
check "a workspace shares as a link of its own" "$SL" "^jmux://pair?k=.*&n=Robin&h=127.0.0.1&p=[1-9][0-9]*$"
check "...its key isn't this Mac's pairing key" "$([ "$(echo "$SL" | sed 's/.*k=//; s/&.*//')" != "$(echo "$LINK" | sed 's/.*k=//; s/&.*//')" ] && echo different)" "^different$"
BEH=$(BJ events head)
check "...and joins a sidebar like another Mac" "$($CLI fleet add "$SL")" "^added	Robin$"
wait_for '[ "$($CLI fleet | grep -c ^Robin)" = 1 ]'
check "only that workspace comes with it" "$($CLI fleet | grep ^Robin | cut -f1-3)" "^Robin	docs agent	blocked$"
check "...and they can see who's there" "$(BJ events --once --since $BEH | grep -c share-joined)|$(BJ share list | cut -f2,3,5)" "^1|docs agent	can look	[^n]"
check "its screen reads here" "$($CLI fleet read Robin "$BA")" "use staging"
check "...another workspace's doesn't" "$($CLI fleet read Robin "$BW")" "^error: no such pane in what's shared"
check "...nor does whatever is in front, with no pane named" "$($CLI fleet read Robin "")" "^error: no such pane in what's shared"
check "a guest who can look can't type" "$($CLI fleet send Robin "$BA" 'echo intruder\r')" "^error: you can look at this"
check "...or answer the agent" "$($CLI fleet decide Robin allow "$BA")|$(bagent "$BA")" "^error: you can look at this.*|blocked$"
(export JMUX_PANE_ID="$BA"; BJ notify "Docs" "Run ./deploy.sh?" >/dev/null)
check "a comment lands on the pane, with who said it" "$($CLI fleet comment Robin "$BA" "$(printf 'try the\033[31m staging key')")|$(BJ comments | cut -f1,2,5)" "^ok|1	docs agent	try the \[31m staging key$"
$CLI fleet tick >/dev/null
check "...and doesn't stand where the agent's question does" "$($CLI fleet | grep ^Robin | cut -f5)" "^Run ./deploy.sh?$"
check "...and isn't typed into anything" "$(BJ read "$BA" | grep -c 'staging key')" "^0$"
BJ snapshot "$SHOTS/shared-row.png" >/dev/null; $CLI fleet show Robin 'docs agent' >/dev/null; sleep 1.5; $CLI snapshot "$SHOTS/shared-pane.png" fleet >/dev/null
BJ agent working "$BA" >/dev/null
check "a comment goes to the agent when you say so" "$(BJ comments give 1)|$(BJ comments | grep -c .)|$(BJ inbox "$BA" | grep -c 'staging key')" "^queued|0|1$"
BJ share stop >/dev/null
wait_for '[ "$($CLI fleet machines | grep ^Robin | cut -f2)" = offline ]'
check "stopping it cuts them off" "$($CLI fleet machines | grep ^Robin | cut -f2)|$($CLI fleet | grep -c ^Robin)" "^offline|0$"
$CLI fleet remove Robin >/dev/null
$CLI fleet add "$(shlink "$BA" --control --for 30m)" >/dev/null
wait_for '[ "$($CLI fleet | grep -c ^Robin)" = 1 ]'
check "with --control they can type in it" "$($CLI fleet send Robin "$BA" '\003\r')|$($CLI fleet send Robin "$BA" 'echo guest-$((6*7))\r')" "^ok|ok$"
wait_for 'BJ read "$BA" | grep -q "^guest-42"'
check "...and it runs there" "$(BJ read "$BA" | grep -c '^guest-42$')" "^1$"
check "...for as long as you said" "$(BJ share list | cut -f3,4)" "^can type	\(29\|30\) min left$"
check "...and still not in the next workspace" "$($CLI fleet send Robin "$BW" 'echo intruder\r')|$(BJ read "$BW" | grep -c intruder)" "^error: no such pane in what's shared|0$"
check "a time that isn't one is refused" "$(BJ share "$BA" --for soon 2>&1)" "^error: --for is a time"
$CLI fleet remove Robin >/dev/null
kill $FBPID 2>/dev/null; wait $FBPID 2>/dev/null
i=0; until [ "$($CLI fleet machines | cut -f2)" = offline ] || [ $i -gt 60 ]; do sleep 0.25; i=$((i+1)); done
check "a Mac that goes away shows offline, and its agents leave" "$($CLI fleet machines | cut -f2,4)|$($CLI fleet | grep -c .)" "^offline	0|0$"
check "removing a Mac forgets it" "$($CLI fleet remove M4)|$($CLI fleet machines)" "^removed	M4 mini|$"

# 15.0: plugins: scripts in the config folder add badges and actions to each workspace's row, on their own clock
PD="$DIR/cfg/jmux/plugins"; mkdir -p "$PD"
PR="$DIR/prepo"; mkdir -p "$PR"; git -C "$PR" init -q -b main; git -C "$PR" -c user.name=qa -c user.email=qa@example.invalid commit -q --allow-empty -m init
printf 'a\n// TODO one\n// TODO two\n' > "$PR/a.js"; touch "$PR/.qa-plugin-repo"
cat > "$PD/todo.1s.sh" <<'P'
#!/bin/sh
[ -f .qa-plugin-repo ] || exit 0
n=$(cat *.js | grep -c TODO)
echo "$n todos | color=orange help=TODO lines here"
echo "---"
echo "List them | send=grep -n TODO a.js"
echo "Mark it | run=touch plugin-ran"
echo "Open the board | href=https://example.com/board"
echo "Just a label"
P
printf '#!/bin/sh\necho "$JMUX_WORKSPACE_NAME on ${JMUX_BRANCH:-none} | color=blue"\n' > "$PD/where.2s.sh"
printf '#!/bin/sh\necho boom >&2\nexit 3\n' > "$PD/broken.1s.sh"
printf 'echo not a plugin\n' > "$PD/README.txt"
chmod +x "$PD/todo.1s.sh" "$PD/where.2s.sh" "$PD/broken.1s.sh"
$CLI new "$PR" plugrepo >/dev/null; sleep 1.5
pbadges() { $CLI list --json | python3 -c "import json,sys; print('|'.join(p['text'] for w in json.load(sys.stdin) if w['name']=='$1' for p in w.get('plugins',[])))"; }
check "plugins are the scripts in the folder, each on its own clock" "$($CLI plugins | cut -f1,2 | tr '\t\n' ':,')" "^broken:1,todo:1,where:2,$"
$CLI plugins run >/dev/null
i=0; until [ "$(pbadges plugrepo)" = "2 todos|plugrepo on main" ] || [ $i -gt 20 ]; do sleep 0.25; i=$((i+1)); done
check "...each puts a badge on the workspace's row" "$(pbadges plugrepo)" "^2 todos|plugrepo on main$"
check "...run in that workspace's folder, so another row gets its own" "$($CLI plugins show 1 | grep -c '^todo')" "^0$"
printf '// TODO three\n' >> "$PR/a.js"
i=0; until [ "$(pbadges plugrepo)" = "3 todos|plugrepo on main" ] || [ $i -gt 20 ]; do sleep 0.25; i=$((i+1)); done
check "...and keeps up as things change" "$(pbadges plugrepo)" "^3 todos|plugrepo on main$"
check "lines after --- are the badge's actions" "$($CLI plugins show plugrepo | grep '^	' | cut -f2-4 | tr '\t\n' ' ;')" "^1 List them send;2 Mark it run;3 Open the board href;4 Just a label -;$"
EH=$($CLI events head)
check "a run action runs in the workspace's folder" "$($CLI plugins do todo 2 plugrepo)" "^ok$"
i=0; until [ -f "$PR/plugin-ran" ] || [ $i -gt 20 ]; do sleep 0.25; i=$((i+1)); done
check "...and it happened" "$(test -f "$PR/plugin-ran" && echo yes)" "^yes$"
$CLI plugins do todo 1 plugrepo >/dev/null; sleep 0.8
check "a send action types into the workspace's pane" "$($CLI read plugrepo)" "4:// TODO three"
$CLI plugins do todo 3 plugrepo >/dev/null
check "an href action opens the link" "$($CLI events --once --since $EH | grep plugin-open | cut -f5)" "^https://example.com/board$"
check "a line with no action is only a label" "$($CLI plugins do todo 4 plugrepo)" "^error: that line has no action$"
check "a failing plugin says why, and shows no badge" "$($CLI plugins | grep '^broken' | cut -f4)|$($CLI list --json | grep -c '\"name\":\"broken\"')" "^boom|0$"
printf '#!/bin/sh\nsleep 5\necho late\n' > "$PD/slow.1s.sh"; chmod +x "$PD/slow.1s.sh"; printf 'plugin-timeout = 1\n' >> "$DIR/cfg/jmux/config"
$CLI plugins run slow plugrepo >/dev/null
check "a plugin that hangs is stopped" "$($CLI plugins | grep '^slow' | cut -f4)" "^timed out after 1s$"
# 60 s of background sleep holds the plugin's output open; its badge must not wait for that
printf '#!/bin/sh\necho left one running\nsleep 60 &\n' > "$PD/bg.1s.sh"; chmod +x "$PD/bg.1s.sh"
i=0; until pbadges plugrepo | grep -q "left one running" || [ $i -gt 20 ]; do sleep 0.25; i=$((i+1)); done
check "a plugin that leaves something running still shows its badge" "$(pbadges plugrepo)" "left one running"
rm -f "$PD/bg.1s.sh"
rm -f "$PD/slow.1s.sh"; sed -i '' '/^plugin-timeout/d' "$DIR/cfg/jmux/config"
$CLI select "$($CLI list --json | python3 -c "import json,sys; print([w['id'] for w in json.load(sys.stdin) if w['name']=='plugrepo'][0])")" >/dev/null; sleep 0.8
check "a row's actions are in the palette" "$($CLI palette 'list them' | head -1)" "^List them"
$CLI snapshot "$SHOTS/plugins.png" >/dev/null
rm -f "$PD/where.2s.sh"; sleep 1.5
check "removing a plugin takes its badges away" "$(pbadges plugrepo)" "^3 todos$"
check "plugins new writes a starter, ready to run" "$($CLI plugins new mine)|$(test -x "$PD/mine.30s.sh" && echo x)" "/plugins/mine.30s.sh|x$"
rm -f "$PD"/*; $CLI key w cmd,shift >/dev/null; sleep 0.5

# 16.0: the side panel: TUIs on the right that stay put across workspaces; follow ones get a copy per workspace
cat > "$DIR/fake-tui" <<'T'
#!/bin/sh
clear; echo "fake-tui in $PWD"; read x; exit 0
T
chmod +x "$DIR/fake-tui"
mkdir -p "$DIR/side-a" "$DIR/side-b"
SA=$($CLI new "$DIR/side-a" side-a | tail -1); sleep 1
sidef() { $CLI side list | sed -n "${1}p" | cut -f"$2"; }
check "an empty side panel says how to add to it" "$($CLI side)" "^error: nothing in the side panel yet"
check "a TUI goes in the side panel" "$($CLI side add "$DIR/fake-tui" --follow)|$($CLI side list | cut -f1-3,7 | tr '\t' ' ')" "^1|1 fake-tui follow \*$"
S1=$(sidef 1 5); i=0; until $CLI read "$S1" | grep -q "fake-tui in" || [ $i -gt 40 ]; do sleep 0.25; i=$((i+1)); done
check "...running in the workspace's folder" "$($CLI read "$S1" | tr -d '\n')" "fake-tui in .*side-a"
check "...and remembered for next launch" "$(python3 -c "import json; d=json.load(open('$DIR/side.json')); print(len(d['items']), d['items'][0]['follow'], d['visible'])")" "^1 True True$"
$CLI new "$DIR/side-b" side-b >/dev/null; sleep 1.5
S2=$(sidef 1 5); i=0; until $CLI read "$S2" | grep -q "fake-tui in" || [ $i -gt 40 ]; do sleep 0.25; i=$((i+1)); done
check "another workspace gets its own copy, in its own folder" "$([ "$S1" != "$S2" ] && echo new)|$($CLI read "$S2" | tr -d '\n' | grep -o 'fake-tui in.*side-b')|$(sidef 1 6)" "^new|fake-tui in.*side-b|2$"
$CLI select "$($CLI list --json | python3 -c "import json,sys; print([w['id'] for w in json.load(sys.stdin) if w['name']=='side-a'][0])")" >/dev/null; sleep 0.5
check "...and going back shows the first one again" "$(sidef 1 5)" "^$S1$"
check "a shared item is one copy for every workspace" "$($CLI side add "$DIR/fake-tui" --name logs)|$(sidef 2 2)|$(sidef 2 3)|$(sidef 2 7)" "^2|logs|-|\*$"
check "items switch like tabs" "$($CLI side select 1)|$(sidef 1 7)|$(sidef 2 7)" "^ok|\*|$"
check "...at the panel's width" "$(python3 -c "import json; print(int(json.load(open('$DIR/side.json'))['width']))")" "^460$"
$CLI snapshot "$SHOTS/side.png" >/dev/null
$CLI side width 520 >/dev/null; sleep 0.5; $CLI side hide >/dev/null; $CLI side show >/dev/null; sleep 0.5
check "...and keeps a width you give it" "$(python3 -c "import json; print(int(json.load(open('$DIR/side.json'))['width']))")" "^520$"
$CLI key b cmd,opt >/dev/null; sleep 0.5
check "⌥⌘B hides it, and the workspace keeps the window" "$(sidef 1 7)|$($CLI side list | grep -c fake-tui)" "^|2$"
check "...and brings it back" "$($CLI side show)|$(sidef 1 7)" "^shown|\*$"
EH=$($CLI events head)
$CLI send 'q\r' "$S1" >/dev/null
i=0; until [ "$($CLI side status)" = "fake-tui quit" ] || [ $i -gt 40 ]; do sleep 0.25; i=$((i+1)); done
check "a TUI that quits leaves a way to start it again" "$($CLI side status)|$($CLI events --once --since $EH | cut -f2 | grep -c side-exited)" "^fake-tui quit|1$"
$CLI side restart >/dev/null; sleep 1
check "...which starts a fresh copy" "$($CLI side status)|$([ "$(sidef 1 5)" != "$S1" ] && echo new)" "^running|new$"
$CLI select "$($CLI list --json | python3 -c "import json,sys; print([w['id'] for w in json.load(sys.stdin) if w['name']=='side-b'][0])")" >/dev/null; sleep 0.3
$CLI key w cmd,shift >/dev/null; sleep 1
check "closing a workspace stops its copy" "$(sidef 1 6)" "^1$"
check "items come out" "$($CLI side remove 2)|$($CLI side remove 1)|$($CLI side list)|$($CLI side)" "^removed	logs|removed	fake-tui||error: nothing"
$CLI select "$($CLI list --json | python3 -c "import json,sys; print([w['id'] for w in json.load(sys.stdin) if w['name']=='side-a'][0])")" >/dev/null; $CLI key w cmd,shift >/dev/null; sleep 0.5

# 17.0: plans: a planner agent writes the checklist from a goal; you look it over, then the tasks run
PL="$DIR/plrepo"; mkdir -p "$PL"; git -C "$PL" init -q -b main; git -C "$PL" config user.email qa@example.com; git -C "$PL" config user.name QA
echo base > "$PL/base.txt"; git -C "$PL" add -A; git -C "$PL" commit -qm base
cat > "$DIR/fake-plan-agent" <<'AGENT'
#!/bin/sh
# Stand-in for an agent: plans when asked to write a checklist, otherwise does the task and commits.
J="$JMUX_CLI"; t="$1"
case "$t" in
  *"Markdown checklist to "*)
    f=$(printf '%s' "$t" | grep -o '/[^ ]*\.md' | head -1)
    "$J" agent working >/dev/null; sleep 0.5
    case "$t" in *nothing*) ;; *) printf '# Plan\n- [ ] add alpha file\n- [ ] add beta file\n' > "$f" ;; esac
    "$J" agent idle >/dev/null ;;
  *) "$J" agent working >/dev/null; sleep 0.3; echo "$t" > "$(printf '%s' "$t" | tr ' ' '-').txt"; git add -A; git commit -qm "$t"; "$J" agent idle >/dev/null ;;
esac
AGENT
chmod +x "$DIR/fake-plan-agent"
JC="$PWD/$CLI"; EH=$($CLI events head)
check "planning needs a repo" "$(cd / && $JC tasks plan 'anything')" "^error: / isn't in a git repo$"
check "a goal starts a planner" "$(cd "$PL" && $JC tasks plan 'add two files' --agent "$DIR/fake-plan-agent" --max 2 | cut -f1,2)" "^planning	.*/plans/plrepo-add-two-files.md$"
check "...in its own workspace, heading the run's group" "$($CLI list --json | python3 -c "import json,sys; print([w.get('group') for w in json.load(sys.stdin) if w['name']=='Plan: add two files'][0])")" "^add two files$"
i=0; until [ "$($CLI tasks plan | cut -f1)" = ready ] || [ $i -gt 60 ]; do sleep 0.25; i=$((i+1)); done
check "the planner writes the checklist, and jmux says it's ready" "$($CLI tasks plan | cut -f1,3)" "^ready	2$"
check "...on the planner's row" "$($CLI list --json | python3 -c "import json,sys; print([w.get('task') for w in json.load(sys.stdin) if w['name']=='Plan: add two files'][0])")" "^Plan ready · 2 tasks"
check "...and to automations" "$($CLI events --once --since $EH | cut -f2 | grep -E '^plan-' | tr '\n' ' ')" "^plan-started plan-ready $"
check "a ready plan is in the palette" "$($CLI palette 'start tasks' | grep -c 'Start Tasks: add two files')" "^1$"
PF=$($CLI tasks plan | cut -f2); printf -- '- [ ] add gamma file\n' >> "$PF"
check "it starts as written, edits and all" "$($CLI tasks go | cut -f6 | tr '\n' ',')" "^add alpha file,add beta file,add gamma file,$"
i=0; until [ "$($CLI tasks | cut -f2 | sort -u | tr '\n' ' ')" = "done " ] || [ $i -gt 120 ]; do sleep 0.25; i=$((i+1)); done
check "...and the tasks run under the planner" "$($CLI tasks | cut -f2 | tr '\n' ' ')|$($CLI tasks plan | cut -f1)|$($CLI list --json | python3 -c "import json,sys; print(sum(1 for w in json.load(sys.stdin) if w.get('group')=='add two files'))")|$($CLI list --json | python3 -c "import json,sys; print([w.get('task') for w in json.load(sys.stdin) if w['name']=='Plan: add two files'][0])")" "^done done done |started|4|Planned 2 tasks$"
(cd "$PL" && $JC tasks plan 'two more' --agent "$DIR/fake-plan-agent" --max 2 --go >/dev/null)
i=0; until [ "$($CLI tasks plan | cut -f1)" = started ] || [ $i -gt 60 ]; do sleep 0.25; i=$((i+1)); done
check "with --go the run starts once the plan is written" "$($CLI tasks plan | cut -f1)|$($CLI tasks | wc -l | tr -d ' ')" "^started|2$"
i=0; until [ "$($CLI tasks | cut -f2 | sort -u | tr '\n' ' ')" = "done " ] || [ $i -gt 120 ]; do sleep 0.25; i=$((i+1)); done
(cd "$PL" && $JC tasks plan 'nothing at all' --agent "$DIR/fake-plan-agent" >/dev/null)
i=0; until [ "$($CLI tasks plan | cut -f1)" = empty ] || [ $i -gt 60 ]; do sleep 0.25; i=$((i+1)); done
check "a planner that writes nothing says so" "$($CLI tasks plan | cut -f1)|$($CLI list --json | python3 -c "import json,sys; print([w.get('task') for w in json.load(sys.stdin) if w['name']=='Plan: nothing at all'][0])")" "^empty|No plan written"
check "...and there's nothing to start" "$($CLI tasks go)" "^error: the plan is empty$"
for w in $($CLI list --json | python3 -c "import json,sys; [print(w['id']) for w in json.load(sys.stdin) if w.get('group') in ('add two files','two more','nothing at all')]"); do $CLI select "$w" >/dev/null; $CLI key w cmd,shift >/dev/null; sleep 0.3; done

# 28.0: flow repair: a missed label names the closest one there; jmux flow fix rewrites the line and runs it again
mkdir -p "$DIR/ff"; cp "$DIR/page.html" "$DIR/ff/"
printf 'browser open page.html\nbrowser click "Press it"\n' > "$DIR/ff/miss.flow"
check "a missed label names the closest one on the page, and how to fix the flow" "$($CLI flow run "$DIR/ff/miss.flow" | tr '\n' '~' | sed 's/ · screenshot.*//')" '^✓ 1 browser open page.html~✗ 2 browser click "Press it"~    nothing matches Press it; did you mean "Press me"?~    jmux flow fix miss.flow puts that in the flow~FAIL at step 2 of 2 (line 2)$'
printf '# Press it\nbrowser open page.html\n  browser click "Press it"\nbrowser expect text clicked\n' > "$DIR/ff/fix.flow"
check "jmux flow fix rewrites the line and runs the flow again" "$($CLI flow fix "$DIR/ff/fix.flow" | tr '\n' '~')|$(sed -n 3p "$DIR/ff/fix.flow")|$($CLI flow fix "$DIR/ff/fix.flow" >/dev/null; echo $?)" '^line 3: browser click "Press it" → browser click "Press me"~✓ 1 browser open page.html~✓ 2 browser click "Press me"~✓ 3 browser expect text clicked~PASS 3/3 steps in [0-9.]*s~|  browser click "Press me"|0$'
printf 'browser click Zebra\n' > "$DIR/ff/far.flow"; printf 'set B "Press it"\nbrowser click ${B}\n' > "$DIR/ff/var.flow"
check "...and leaves alone what it can't be sure of" "$($CLI flow fix "$DIR/ff/far.flow" | head -3 | tr '\n' '~')$($CLI flow fix "$DIR/ff/far.flow" >/dev/null; echo $?)|$($CLI flow fix "$DIR/ff/var.flow" | sed -n 2p)" '^nothing to fix~✗ 1 browser click Zebra~    nothing matches Zebra~1|can.t fix line 2 by itself (it uses ${…} or an included flow): "Press it" is now "Press me"$'

# Workspaces name themselves from the first prompt (5.2)
$CLI new /tmp >/dev/null; sleep 0.8; AN=$(field 1)
echo '{"hook_event_name":"UserPromptSubmit","prompt":"Can you please fix the failing login tests in the auth module?"}' | JMUX_PANE_ID=$AN $CLI claude-hook
check "the first prompt names the workspace" "$($CLI list | grep '^ *[0-9]* \*')" "Fix failing login tests"
echo '{"hook_event_name":"UserPromptSubmit","prompt":"now refactor everything"}' | JMUX_PANE_ID=$AN $CLI claude-hook
check "a later prompt doesn't rename it" "$($CLI list | grep '^ *[0-9]* \*')" "Fix failing login tests"
$CLI rename "mine" >/dev/null
check "a name set by hand wins" "$($CLI list | grep '^ *[0-9]* \*')" "mine"
$CLI key w cmd,shift >/dev/null
mkdir -p "$DIR/cfg/jmux"; printf 'auto-name-command = cat >/dev/null; echo Stub Title\n' > "$DIR/cfg/jmux/config"
$CLI new /tmp >/dev/null; sleep 0.8; AN=$(field 1)
echo '{"hook_event_name":"UserPromptSubmit","prompt":"anything at all"}' | JMUX_PANE_ID=$AN $CLI claude-hook; sleep 2
check "auto-name-command can name it instead" "$($CLI list | grep '^ *[0-9]* \*')" "Stub Title"
$CLI key w cmd,shift >/dev/null; rm -f "$DIR/cfg/jmux/config"

# Keybinds from the config; the palette lists every menu action (5.0)
mkdir -p "$DIR/cfg/jmux"; printf 'keybind = cmd+shift+y=split-right\nkeybind = cmd+d=none\nkeybind = cmd+j=no-such-action\n' > "$DIR/cfg/jmux/config"
check "reload names a keybind that didn't apply" "$($CLI reload)" "no-such-action"
KB=$(field 2)
check "a keybind adds a shortcut" "$($CLI key y cmd,shift >/dev/null; field 2)" "$((KB + 1))"
check "=none frees a shortcut" "$($CLI key d cmd)" unhandled
$CLI key w cmd >/dev/null
check "the palette lists menu actions" "$($CLI palette 'reopen closed')" "^Reopen Closed Pane"
check "...and agent hook setup" "$($CLI palette 'agent hooks')" "^Set Up Agent Hooks"
$CLI palette-close >/dev/null

# Config reload (Settings writes ~/.config/jmux/config)
mkdir -p "$DIR/cfg/jmux"; printf 'font-family = Menlo\n' > "$DIR/cfg/jmux/config"
check "reload reads the jmux config" "$($CLI reload)" "Menlo"

# Screenshots with a neutral prompt
$CLI list >/dev/null
for id in $(printf 'panes\n' | nc -U "$JMUX_SOCKET" 2>/dev/null); do clean_prompt "$id"; done
sleep 1
$CLI snapshot "$SHOTS/main.png" >/dev/null
check "snapshot" "$(test -s "$SHOTS/main.png" && echo yes)" yes

$CLI quit >/dev/null; sleep 0.5
kill $PID 2>/dev/null

# Detach and reattach (6.0): with detach = true, shells live in jmuxd and outlast the app
D2=$(mktemp -d /tmp/jmuxqd.XXXX); mkdir -p "$D2/cfg/jmux" "$D2/cfg/ghostty"
cp "$DIR/cfg/ghostty/config" "$D2/cfg/ghostty/config"; printf 'detach = true\n' > "$D2/cfg/jmux/config"
export JMUX_QA_DIR="$D2" JMUX_SOCKET="$D2/jmux.sock" XDG_CONFIG_HOME="$D2/cfg" JMUXD_SOCKET="$D2/jmuxd.sock"
JMUXD=build/jmux.app/Contents/MacOS/jmuxd
launch; sleep 1
$CLI send "export QA_MARK=survived; cd /tmp\\n" >/dev/null; sleep 1
check "detach: the shell lives in jmuxd" "$($JMUXD list | wc -l | tr -d ' ')" 1
DPORT=$((40000 + $$ % 9000 + 7)); $CLI send "nc -l $DPORT\\n" >/dev/null; sleep 5.5
check "detach: ports are still found" "$(field 6)" "$DPORT"
$CLI send '\003' >/dev/null; sleep 0.5
$CLI quit >/dev/null; sleep 1; kill $PID 2>/dev/null; sleep 0.5
check "detach: quitting jmux leaves the shell running" "$($JMUXD list | wc -l | tr -d ' ')" 1
launch; sleep 1.5
$CLI send 'echo "mark=$QA_MARK"\n' >/dev/null; sleep 1
check "detach: a relaunch reattaches the same shell" "$($CLI read --lines 30)" "^mark=survived"
i=0; until $CLI read --lines 300 | grep -q "export QA_MARK" || [ $i -gt 40 ]; do sleep 0.25; i=$((i+1)); done
check "detach: its earlier output comes back too" "$($CLI read --lines 300)" "export QA_MARK"
$CLI new /tmp extra >/dev/null; sleep 1.2
check "detach: a new pane gets its own session" "$($JMUXD list | wc -l | tr -d ' ')" 2
$CLI key w cmd,shift >/dev/null; sleep 1
check "detach: closing a pane ends its session" "$($JMUXD list | wc -l | tr -d ' ')" 1
$CLI snapshot "$SHOTS/detach.png" >/dev/null
$CLI quit >/dev/null; sleep 0.5; kill $PID 2>/dev/null
for s in $($JMUXD list | cut -f1); do $JMUXD kill "$s" >/dev/null; done
