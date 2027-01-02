# Reviewing what agents did: the diff pane, checkpoints, hibernation, Gemini hooks, jmux top.
# Run by qa.sh, which sources qa/setup.sh and starts a fresh jmux first.

$CLI send 'cd /tmp && clear\n' >/dev/null; sleep 1.5; mkdir -p "$DIR/cfg/jmux"

# Diff review pane (7.0)
RV="$DIR/rv"; git init -q -b main "$RV"; printf 'one\ntwo\nthree\n' > "$RV/a.txt"
git -C "$RV" add a.txt; git -C "$RV" -c user.name=qa -c user.email=qa@example.invalid commit -q -m a
printf 'one\nTWO <b>\nthree\n' > "$RV/a.txt"; printf 'brand new\n' > "$RV/new.txt"
$CLI new "$RV" rv >/dev/null; sleep 1
RVP=$($CLI list --json | python3 -c "import json,sys; print([w for w in json.load(sys.stdin) if w['name']=='rv'][0]['panes'][0]['id'])")
$CLI agent working "$RVP" >/dev/null
RP=$($CLI review); sleep 1.5
check "review opens a pane beside the shell" "$($CLI list | grep ' rv ')" "rv"
RH=$(ls "$DIR"/review/*.html | head -1)
check "the diff shows the change, escaped" "$(cat "$RH")" "TWO &lt;b&gt;"
check "...and the removed line" "$(grep -c 'class=del' "$RH")" 1
check "...and untracked files" "$(cat "$RH")" "new.txt"
$CLI review-js "comment(document.querySelector('tr.add[data-ref]')); document.querySelector('tr.comment textarea').value='use lowercase'; send()" >/dev/null; sleep 1
check "a line comment goes to the agent" "$($CLI inbox "$RVP")" "queued	review	Review comments on your changes:"
check "...naming the file and line" "$($CLI inbox "$RVP")" "a.txt:2: use lowercase"
printf '<script>webkit.messageHandlers.jmux.postMessage({type:"review",comments:[{ref:"x",text:"forged"}]})</script>' > "$DIR/forge.html"
$CLI browser open "$DIR/forge.html" >/dev/null; sleep 1
check "a page of someone else's can't send review comments" "$($CLI inbox "$RVP" | grep -c forged)" "^0$"
$CLI snapshot "$SHOTS/review.png" >/dev/null
$CLI select "$($CLI list | grep -n ' rv ' | cut -d: -f1)" >/dev/null; $CLI key w cmd,shift >/dev/null
# The whole branch and the index (36.0)
G="git -C $RV -c user.name=qa -c user.email=qa@example.invalid"
$G checkout -q -b topic; $G add a.txt; $G commit -q -m topic; printf 'stage me\n' > "$RV/s.txt"; $G add s.txt; printf 'loose\n' > "$RV/loose.txt"
$CLI new "$RV" rvb >/dev/null; sleep 1; RVW=$($CLI state | cut -f1)
rvpage() { cat "$(ls -t "$DIR"/review/*.html | head -1)"; }
$CLI review rvb --branch >/dev/null; sleep 0.5
check "review --branch shows committed work since main" "$(rvpage)" "TWO &lt;b&gt;"
check "...and untracked files, and names the base" "$(rvpage | grep -c 'loose.txt')|$(rvpage)" "since main"
$CLI review rvb --staged >/dev/null; sleep 0.5
check "review --staged shows only the index" "$(rvpage | grep -c 'TWO &lt;b&gt;\|loose.txt')|$(rvpage | grep -o 'class=path>[^<]*')" "^0|class=path>s.txt$"
check "review --branch with no such base says so" "$($CLI review rvb --branch nope)" "^error: can't compare"
# Turn checkpoints: review the last turn, undo it, undo the undo (37.0)
prompt() { printf '{"hook_event_name":"UserPromptSubmit","session_id":"qa-turns","prompt":"%s"}' "$1" | JMUX_PANE_ID=$RVW $CLI claude-hook >/dev/null; }
check "no turns before the first prompt" "$($CLI turns "$RVW")" "no turns saved"
H0=$(git -C "$RV" rev-parse HEAD); I0=$(git -C "$RV" diff --cached | cksum)
prompt "first job"
check "a working agent's files can't be undone" "$($CLI undo --pane "$RVW" 2>&1)" "still working"
printf 'by turn one\n' > "$RV/one.txt"; printf 'changed\n' > "$RV/a.txt"; $CLI agent idle "$RVW" >/dev/null
prompt "second job"
printf 'two\n' > "$RV/a file, two.txt"; rm "$RV/new.txt"; $CLI agent idle "$RVW" >/dev/null
check "each prompt saves a turn" "$($CLI turns "$RVW" | cut -f1,3 | tr '\t\n' ': ')" "^1:first job 2:second job $"
$CLI review rvb --last-turn >/dev/null; sleep 0.5
check "review --last-turn shows only the last turn" "$(rvpage | grep -o 'class=path>[^<]*' | sort | tr '\n' ' ')" "^class=path>a file, two.txt class=path>new.txt $"
check "undo takes the last turn back" "$($CLI undo --pane "$RVW")|$(ls "$RV" | tr '\n' ' ')|$(cat "$RV/a.txt")" "^turn 2 undone: 2 files.*|a.txt loose.txt new.txt one.txt s.txt |changed$"
check "undo again brings it back" "$($CLI undo --pane "$RVW")|$(ls "$RV" | tr '\n' ' ')" "undone: 2 files.*|a file, two.txt a.txt loose.txt one.txt s.txt $"
check "undo 1 goes back before the first turn" "$($CLI undo 1 --pane "$RVW" >/dev/null; ls "$RV" | tr '\n' ' ')$(sed -n 2p "$RV/a.txt")" "^a.txt loose.txt new.txt s.txt TWO <b>$"
check "undo leaves HEAD and the index alone" "$(git -C "$RV" rev-parse HEAD) $(git -C "$RV" diff --cached | cksum)" "^$H0 $I0$"
check "undo of a turn that isn't there says so" "$($CLI undo 99 --pane "$RVW" 2>&1)" "no turn 99"
# A home folder that is a git repo is never pictured: it would copy everything into .git and hold up each prompt
HR="$DIR/homerepo"; mkdir -p "$HR/qa" "$HR/cfg" "$HR/code/app"; git init -q "$HR"; git init -q "$HR/code/app"; git -C "$HR/code/app" -c user.name=qa -c user.email=qa@example.invalid commit -q --allow-empty -m init; echo secret > "$HR/key"; echo x > "$HR/code/app/x.txt"
( HOME="$HR" JMUX_TURN_LIMIT=2 JMUX_QA_DIR="$HR/qa" JMUX_SOCKET="$HR/qa/jmux.sock" XDG_CONFIG_HOME="$HR/cfg" "$APP" >>"$HR/log" 2>&1 & )
hr() { JMUX_SOCKET="$HR/qa/jmux.sock" $CLI "$@"; }
hrpane() { hr list --json | python3 -c "import json,sys; print([w['panes'][0]['id'] for w in json.load(sys.stdin) if w['name']=='$1'][0])"; }
hrgo() { printf 'turn\t%s\tgo\n' "$(hrpane "$1")" | nc -U "$HR/qa/jmux.sock"; }
hrturn() { hr new "$1" "$2" >/dev/null; sleep 1; hrgo "$2"; }
i=0; until hr ping 2>/dev/null | grep -q pong || [ $i -gt 60 ]; do sleep 0.1; i=$((i+1)); done
check "a home folder that's a git repo is never pictured" "$(hrturn "$HR" athome)|$(git -C "$HR" count-objects | cut -d' ' -f1)" "^none|0$"
check "...a repo inside it still is" "$(hrturn "$HR/code/app" inapp)" "^1$"
# A picture that takes too long (a slow git filter here) is given up, and undo never reaches past it to the turn before
echo kept > "$HR/code/app/x.txt"; git -C "$HR/code/app" config filter.slow.clean 'sleep 7; cat'; echo '*.txt filter=slow' > "$HR/code/app/.gitattributes"
check "a picture that takes too long is given up" "$(T0=$(date +%s); echo "$(hrgo inapp)|$(($(date +%s) - T0 < 6))")" "^none|1$"
check "...undo says so instead of undoing the turn before" "$(hr undo --pane "$(hrpane inapp)" 2>&1)|$(cat "$HR/code/app/x.txt")" "turn 2 has no picture.*jmux undo 1 .*|kept$"
check "...review --last-turn says so too" "$(hr review inapp --last-turn 2>&1)" "turn 2 has no picture"
check "...and undo itself has no time limit" "$(hr undo 1 --pane "$(hrpane inapp)" 2>&1)|$(cat "$HR/code/app/x.txt")" "turn 1 undone.*|x$"
hr quit >/dev/null 2>&1
# Hibernation: an idle agent quits and comes back with its session (38.0)
$CLI send "sh -c 'trap \"exit 0\" TERM; while :; do sleep 0.2; done' # agent\n" "$RVW" >/dev/null; sleep 1
$CLI agent working "$RVW" >/dev/null
check "a working agent doesn't hibernate" "$($CLI hibernate "$RVW" 2>&1)" "agent is working"
$CLI agent idle "$RVW" >/dev/null; $CLI resume-cmd "" "$RVW" >/dev/null
check "nor does one jmux can't resume" "$($CLI hibernate "$RVW" 2>&1)" "nothing says how to resume"
$CLI resume-cmd "echo woke-up-again" "$RVW" >/dev/null
pjson() { $CLI list --json | python3 -c "import json,sys; p=[p for w in json.load(sys.stdin) for p in w['panes'] if p['id']=='$RVW'][0]; print(p.get('agent','none'), p.get('asleep',False), p.get('status',''))"; }
check "hibernate quits an idle agent" "$($CLI hibernate "$RVW"); $(sleep 0.8; pjson); $($CLI load | grep rvb | cut -f5)" "^ok; none True Asleep; 1$"
check "...and can't twice" "$($CLI hibernate "$RVW" 2>&1)" "already asleep"
check "wake runs its resume command" "$($CLI wake "$RVW"); $(sleep 0.8; pjson); $($CLI read "$RVW" --lines 8)" "woke-up-again"
$CLI agent idle "$RVW" >/dev/null; $CLI resume-cmd "echo hello-again" "$RVW" >/dev/null
$CLI send "sleep 300\n" "$RVW" >/dev/null; $CLI select 1 >/dev/null
printf 'hibernate-after = 0.02\n' >> "$DIR/cfg/jmux/config"; sleep 6.5
check "hibernate-after puts an agent out of sight to sleep" "$(pjson)" "True Asleep"
sed -i '' '/^hibernate-after/d' "$DIR/cfg/jmux/config"; $CLI wake "$RVW" >/dev/null; $CLI select rvb >/dev/null; sleep 0.8  # the woken command ends, and takes its agent with it
# How long, and the last event (41.0)
$CLI agent working "$RVW" >/dev/null; JMUX_PANE_ID=$RVW $CLI notify Claude "Run make deploy?" >/dev/null; $CLI agent blocked "$RVW" >/dev/null; sleep 2.2
since() { $CLI list --json | python3 -c "import json,sys; p=[p for w in json.load(sys.stdin) for p in w['panes'] if p['id']=='$RVW'][0]; print(p.get('agent'), p.get('agentSeconds',-1)>=2, p.get('event'))"; }
check "list --json says how long an agent has waited, and on what" "$(since)" "^blocked True Run make deploy?$"
check "jmux agents puts the one that needs you first" "$($CLI agents | head -1)" "^Needs you  *now .*Run make deploy?$"
$CLI agent blocked "$RVW" >/dev/null
check "...the same state again keeps the clock running" "$(since)" "^blocked True"
$CLI agent off "$RVW" >/dev/null
check "...and an agent that left is gone" "$(since)" "^None False None$"
check "waits read as now, minutes, hours and days" "$(for s in 59 60 3599 7200 200000; do $CLI age $s; done | tr '\n' ' ')" "^now 1m 59m 2h 2d $"
# Gemini CLI hooks, and agents without hooks (39.0)
gem() { printf '%s' "$1" | JMUX_PANE_ID=$RVW $CLI gemini-hook; }
gem '{"session_id":"g1","hook_event_name":"BeforeAgent","prompt":"tidy the imports"}' > "$DIR/gem.out"
check "a Gemini prompt marks its pane working" "$($CLI agent "" "$RVW")|$($CLI turns "$RVW" | tail -1)" "^working|.*tidy the imports$"
check "...and prints nothing, which Gemini would read as JSON" "[$(cat "$DIR/gem.out")]" "^\[\]$"
gem '{"session_id":"g1","hook_event_name":"Notification","notification_type":"ToolPermission","message":"Allow shell?"}'
check "a Gemini permission prompt needs you" "$($CLI agent "" "$RVW")" "^blocked$"
gem '{"session_id":"g1","hook_event_name":"AfterAgent","prompt":"x"}'
check "a finished Gemini turn is idle" "$($CLI agent "" "$RVW")" "^idle$"
gem '{"session_id":"g1","hook_event_name":"SessionEnd","reason":"exit"}'
check "leaving Gemini clears it" "$($CLI agent "" "$RVW")" "^off$"
mkdir -p "$GEMINI_CLI_HOME/.gemini"; printf '{"theme":"GitHub","hooks":{"AfterTool":[{"hooks":[{"type":"command","command":"mine.sh"}]}]}}' > "$GEMINI_CLI_HOME/.gemini/settings.json"
$CLI hooks setup --claude "$DIR/h/settings.json" --codex "$DIR/h/config.toml" >/dev/null
check "hooks setup wires Gemini and keeps your settings" "$(grep -c 'jmux gemini-hook' "$GEMINI_CLI_HOME/.gemini/settings.json")|$(tr -d ' \n' < "$GEMINI_CLI_HOME/.gemini/settings.json")" "^5|.*mine.sh.*GitHub"
$CLI hooks remove --claude "$DIR/h/settings.json" --codex "$DIR/h/config.toml" >/dev/null
check "hooks remove takes only jmux out" "$(tr -d ' \n' < "$GEMINI_CLI_HOME/.gemini/settings.json")" '^{"hooks":{"AfterTool":\[{"hooks":\[{"command":"mine.sh","type":"command"}\]}\]},"theme":"GitHub"}$'
printf '#!/bin/sh\nprintf "> "; while read -r l; do i=0; while [ $i -lt 12 ]; do printf "%%0200d\\n" $i; sleep 0.2; i=$((i+1)); done; printf "> "; done\n' > "$DIR/opencode"; chmod +x "$DIR/opencode"
$CLI send "clear; PATH=$DIR:\$PATH\n" "$RVW" >/dev/null; sleep 0.5; $CLI send "opencode\n" "$RVW" >/dev/null; sleep 1.5
check "OpenCode shows as an agent, idle at its prompt" "$($CLI agent "" "$RVW")" "^idle$"
$CLI send "go\n" "$RVW" >/dev/null; sleep 1.6
check "...working while it prints" "$($CLI agent "" "$RVW")" "^working$"
sleep 4
check "...and idle again once it goes quiet" "$($CLI agent "" "$RVW")" "^idle$"
$CLI send '\003' "$RVW" >/dev/null; sleep 1
check "...and gone when it exits" "$($CLI agent "" "$RVW")" "^off$"
# jmux top, jmux close, jmux <folder> (36.0)
check "top lists each workspace with memory" "$($CLI top | grep rvb)" "rvb .*% .* MB .*[1-9]"
$CLI agent working "$RVW" >/dev/null
check "close refuses a busy agent" "$($CLI close --workspace rvb 2>&1)" "agent there is working"
N0=$($CLI list | wc -l | tr -d ' ')
check "close --force closes the workspace" "$($CLI close --workspace rvb --force)|$($CLI list | wc -l | tr -d ' ')" "^ok|$((N0 - 1))$"
check "close of something that isn't there fails" "$($CLI close nope 2>&1; echo $?)" "1$"
check "jmux <folder> opens it as a workspace" "$(cd "$DIR" && "$OLDPWD/$CLI" ./rv >/dev/null); $(sleep 1; $CLI list | cut -c1-34)" " rv "
check "...and a folder that isn't there is an error" "$($CLI ./nope-dir 2>&1)" "no such folder"
$CLI close --workspace rv --force >/dev/null
check "a review outside git is empty, not an error" "$($CLI review 1 | grep -c error)" 0
sleep 0.5; $CLI key w cmd >/dev/null; sleep 0.3
