# Issue to release: a plan, a flow that fails, a fix that makes it pass, a pull request, GitHub's checks, the merge and the
# release, with a person's yes at three gates. GitHub is a stand-in gh over a bare repo, and the agent a script.
# Run by qa.sh, which sources qa/setup.sh and starts a fresh jmux first.

$CLI send 'cd /tmp && clear\n' >/dev/null; sleep 1.5
J="$PWD/$CLI"; R="$DIR/shop"; H="$DIR/hub"; mkdir -p "$R/flows" "$H" "$DIR/cfg/jmux"
git init -q --bare -b main "$DIR/origin.git"; git -C "$R" init -q -b main
git -C "$R" config user.email qa@example.com; git -C "$R" config user.name QA
printf '<html><h1>Shop</h1><p id=total>Total: 3 items</p></html>\n' > "$R/page.html"
printf '# The shop opens\nbrowser open ../page.html\nbrowser wait text "Shop" --timeout 5\n' > "$R/flows/opens.flow"
printf 'grep -q Shop page.html && echo fine\n' > "$R/check.sh"
git -C "$R" add -A; git -C "$R" commit -qm base; git -C "$R" remote add origin "$DIR/origin.git"; git -C "$R" push -q origin main; git -C "$R" remote set-head origin main
# GitHub: issues have titles; a pull request is a file; merging squashes onto main in the bare repo.
cat > "$DIR/gh" <<GH
#!/bin/sh
H="$H"; O="$DIR/origin.git"
GH
cat >> "$DIR/gh" <<'GH'
printf '%s\n' "$*" >> "$H/log"
case "$1 $2" in
  "issue view") case "$*" in *title*) echo "The total counts wrong" ;; *) echo "It says 3 items, I have 4." ;; esac ;;
  "pr create") while [ $# -gt 0 ]; do case "$1" in --head) echo "$2" > "$H/head" ;; --body-file) cp "$2" "$H/body" ;; --title) echo "$2" > "$H/title" ;; esac; shift; done; echo OPEN > "$H/state"; echo "https://github.com/x/shop/pull/7" ;;
  "pr edit") cp "$5" "$H/body" ;;
  "pr view") s=$(cat "$H/state"); c=$(cat "$H/checks" 2>/dev/null || echo '[]')
    printf '{"state":"%s","headRefOid":"%s","mergeable":"MERGEABLE","statusCheckRollup":%s,"mergeCommit":{"oid":"%s"}}\n' "$s" "$(git -C "$O" rev-parse "refs/heads/$(cat "$H/head")")" "$c" "$(cat "$H/oid" 2>/dev/null)" ;;
  "pr merge") h=$(git -C "$O" rev-parse "refs/heads/$(cat "$H/head")"); for a in "$@"; do last=$a; done; [ "$last" = "$h" ] || { echo "head moved" >&2; exit 1; }
    c=$(git -C "$O" -c user.name=QA -c user.email=qa@example.com commit-tree "$h^{tree}" -p main -m "squashed"); git -C "$O" update-ref refs/heads/main "$c"; echo "$c" > "$H/oid"; echo MERGED > "$H/state" ;;
  *) echo '{}' ;;
esac
GH
# The agent: it does what each message asks, and gets some of it wrong the first time when told to.
cat > "$DIR/agent" <<AGENT
#!/bin/sh
J="$J"; SAID="$DIR/said"
AGENT
cat >> "$DIR/agent" <<'AGENT'
mode=$1; shift
save() { git add -A; git commit -qm "$1"; }
right() { printf '# The total counts every item\nbrowser open ../page.html\nbrowser wait text "4 items" --timeout 1\n' > "flows/issue-$N.flow"; }
fix() { sed -i '' 's/3 items/4 items/' page.html; save fix; }
plan() { printf '# Plan\nThe total is typed in by hand. @someone look\nround %s\n' "$(wc -l < "$SAID" | tr -d ' ')" > .jmux-ship/plan.md; }
turn() {
  "$J" agent working; printf '%s\n' "$1" >> "$SAID"; f=flows/issue-$N.flow
  case "$1" in
    *"no yes yet"*) git checkout -q -- . ;;
    *"change nothing. Find the cause"*|*"Change .jmux-ship/plan.md"*) plan; [ "$mode" = eager ] && echo x >> page.html ;;
    *"Now write flows/"*) if [ "$mode" = eager ]; then printf 'browser open ../page.html\nbrowser wait text "Shop" --timeout 1\n' > "$f"; else right; fi ;;
    *"passes on the code as it is"*) right ;;
    *"Now fix the cause"*) if [ "$mode" = eager ]; then printf 'browser open ../page.html\nbrowser wait text "3 items" --timeout 1\n' > "$f"; save cheat; else fix; fi ;;
    *"isn't the flow that failed"*) right; fix ;;
    *"checks failed on GitHub"*|*"reviewed your change says"*) echo "<!-- more -->" >> page.html; save more ;;
  esac
  sleep 0.4; "$J" agent idle
}
N=$(pwd | sed 's/.*issue-\([0-9]*\)-.*/\1/')
turn "$1"
while IFS= read -r line; do turn "$line"; done
AGENT
chmod +x "$DIR/agent" "$DIR/gh"
s() { (cd "$R" && "$J" ship "$@"); }
say() { printf 'ship\t%s\t%s\t%s\t%s\t%s\n' "$1" "$2" "$R" "${3:-}" "${4:-}" | nc -U "$JMUX_SOCKET"; }   # what a person does in the window
at() { printf 'ship\tlist\n' | nc -U "$JMUX_SOCKET" | grep "^#$1	" | cut -f2,3 | tr '\t' ' ' | sed 's/ $//'; }
gets() { i=0; until [ "$(at "$1")" = "$2" ] || [ $i -gt 400 ]; do sleep 0.25; i=$((i+1)); done; at "$1"; }
WT() { ls -d "$R"-worktrees/ship-issue-"$1"-* 2>/dev/null | grep -v release | head -1; }
pane_of() { $CLI list --json | python3 -c "import json,sys; print([p['id'] for w in json.load(sys.stdin) for p in w['panes'] if 'ship-issue-$1' in str(p)][0])"; }

# 91: the plan, and the first gate
check "nothing is on its way to begin with" "$(s)" "^nothing on its way"
check "a repo says what it uses" "$(s set check 'sh check.sh')|$(s set release 'git rev-parse HEAD > ../released')|$(s set | head -2 | tr -s ' ' | tr '\n' ',')" "^check: sh check.sh|release: git rev-parse HEAD > ../released|build -,check sh check.sh,$"
EH=$($CLI events head)
check "ship starts an agent on the issue, in its own worktree" "$(s 12 --agent "$DIR/agent good")|$(WT 12 | grep -c .)|$(s 12 --agent "$DIR/agent good" 2>&1)" "^#12 The total counts wrong: an agent is writing a plan.*|1|error: issue 12 is under way"
check "...which writes a plan, and waits for your yes" "$(gets 12 'planGate yes?')|$(s show 12 | grep -c 'typed in by hand')" "^planGate yes?|1$"
check "...without its notes in git" "$(git -C "$(WT 12)" status --porcelain | wc -l | tr -d ' ')" "^0$"
P12=$(pane_of 12)
check "the gate shows up as an agent that needs you" "$($CLI waiting | grep -c .)" "^[1-9]"
check "an agent can't say yes: not without a terminal" "$(s yes 12 2>&1 </dev/null)" "^error: that's for a person to say"
check "...not from its own pane" "$(say yes 12 '' "$P12")" "^error: that's for a person to say, and this is an agent's pane$"
check "...and not by way of jmux allow" "$($CLI allow "$P12" 2>&1)" "^error: that's a gate, for a person to answer: jmux ship yes 12"
check "a plan can go back with what's missing" "$(say back 12 'mention the cart')|$(sleep 2; gets 12 'planGate yes?')|$(grep -c 'says: mention the cart' "$DIR/said")" "^ok	Sent back|planGate yes?|1$"

# 92 to 96: shown, fixed, proven
check "yes: it writes the flow, jmux sees it fail, it fixes, jmux sees it pass" "$(say yes 12)|$(gets 12 'diffGate yes?')" "^ok	.*|diffGate yes?$"
check "...with the proof: how it failed, the repo's check, the flow and every flow" "$(s show 12 | sed -n '/^## Proof/,/^## Changed/p' | grep '^- ' | sed 's/ ([0-9a-z ]*)$//' | tr '\n' '~')" "^- flows/issue-12.flow failed before the fix: timed out waiting for text 4 items~- sh check.sh~- flows/issue-12.flow passes~- Every flow passes~$"
check "...and nothing has left this Mac yet" "$(git -C "$DIR/origin.git" branch | wc -l | tr -d ' ')|$(test -e "$H/head" && echo pull)" "^1|$"
D=$(WT 12); echo "<!-- late -->" >> "$D/page.html"; git -C "$D" commit -qam late
check "a change after the proofs doesn't ride along on your yes" "$(say yes 12)|$(sleep 2; gets 12 'diffGate yes?')" "^error: it changed after the proofs ran, so they run again.*|diffGate yes?$"

# 97 and 98: the pull request and GitHub's checks
echo '[{"name":"build","status":"COMPLETED","conclusion":"FAILURE"}]' > "$H/checks"
check "yes opens the pull request; checks that fail there go back to the agent, and to you" "$(say yes 12)|$(sleep 3; gets 12 'diffGate yes?')|$(grep -c 'checks failed on GitHub: build' "$DIR/said")" "^ok	Opening the pull request|diffGate yes?|1$"
check "...its description has the plan and the proof, and pings nobody" "$(cat "$H/title")|$(grep -c '^Closes #12' "$H/body")|$(grep -c 'failed before the fix' "$H/body")|$(grep -c '@someone' "$H/body")" "^The total counts wrong|1|1|0$"
echo '[{"name":"build","status":"IN_PROGRESS","conclusion":""}]' > "$H/checks"
say yes 12 >/dev/null; sleep 3
check "...while they run, it waits" "$(at 12)" "^checks$"
echo '[{"name":"build","status":"COMPLETED","conclusion":"CANCELLED"}]' > "$H/checks"
check "...a run GitHub cut off is yours to look at, not the agent's to fix" "$(gets 12 'checks stuck')|$($CLI ship | grep -c "didn't finish build")" "^checks stuck|1$"
echo '[{"name":"build","status":"COMPLETED","conclusion":"SUCCESS"}]' > "$H/checks"
check "...and green brings the last gate" "$(say retry 12)|$(gets 12 'releaseGate yes?')|$(test -e "$H/oid" && echo merged)" "^ok	Carrying on|releaseGate yes?|$"

# 99 and 100: merged, and released from exactly what was merged
check "yes merges it and runs the release" "$(say yes 12)|$(gets 12 done)" "^ok	Merging, then releasing|done$"
check "...from a clean checkout of the merge" "$(cat "$R-worktrees/released")" "^$(cat "$H/oid")$"
check "...which is gone again" "$(ls "$R-worktrees" | grep -c -- '-release$')" "^0$"
check "every step was an event" "$($CLI events --once --since "$EH" | cut -f2 | grep '^ship-' | uniq | tr '\n' ' ')" "ship-started ship-gate .*ship-reproduced .*ship-pull .*ship-merged ship-done"
check "a finished one has nothing left to say yes to" "$(say yes 12)" "^error: nothing to say yes to"

# An agent that cuts corners (the origin gets its old page back first)
git -C "$R" push -q -f origin main; : > "$DIR/said"
s 13 --agent "$DIR/agent eager" >/dev/null
check "files changed before the plan has a yes go back" "$(gets 13 'planGate yes?')|$(grep -c 'the plan has no yes yet' "$DIR/said")|$(git -C "$(WT 13)" status --porcelain | wc -l | tr -d ' ')" "^planGate yes?|1|0$"
say yes 13 >/dev/null
check "a flow that passes without a fix shows nothing, and a changed flow proves nothing" "$(gets 13 'diffGate yes?')|$(grep -c 'passes on the code as it is, so' "$DIR/said")|$(grep -c "isn't the flow that failed before" "$DIR/said")" "^diffGate yes?|1|1$"
check "...and the last word on it is yours" "$(s stop 13)|$(at 13)|$(test -d "$(WT 13)" && echo kept)" "^Stopped. Its worktree.*|stopped|kept$"

# After a relaunch
s 14 --agent "$DIR/agent good" >/dev/null; gets 14 'planGate yes?' >/dev/null
kill $PID; wait $PID 2>/dev/null; launch
check "a gate is still there after a relaunch" "$(gets 14 'planGate yes?')|$(s show 14 | grep -c 'typed in by hand')" "^planGate yes?|1$"
check "...and yes still works, with a fresh agent" "$(say yes 14)|$(gets 14 'diffGate yes?')" "^ok	.*|diffGate yes?$"
$CLI ship window >/dev/null; sleep 1; $CLI snapshot "$SHOTS/ship-window.png" ships >/dev/null; sleep 0.4; $CLI snapshot "$SHOTS/ship-window.png" ships >/dev/null
check "the ship window draws" "$(test -s "$SHOTS/ship-window.png" && echo yes)" "^yes$"
printf '{"ship": {"check": "npm test", "release": "make release"}}\n' > "$R/jmux.json"
check "a repo's jmux.json suggests, and you decide" "$(cd "$R" && "$J" trust | head -2 | tr '\n' '|')|$(git -C "$R" config jmux.shipRelease | cut -c1-13)" "^to prove a fix, in jmux ship: npm test|to release what jmux ship merged: make release||git rev-parse$"
