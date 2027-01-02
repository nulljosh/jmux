# Worktrees, GitHub issues, pins and groups, search, saved layouts.
# Run by qa.sh, which sources qa/setup.sh and starts a fresh jmux first.

$CLI send 'cd /tmp && clear\n' >/dev/null; sleep 1.5; mkdir -p "$DIR/cfg/jmux"
git init -q -b main "$DIR/repo" && git -C "$DIR/repo" -c user.name=qa -c user.email=qa@example.invalid commit -q --allow-empty -m init
$CLI new "$DIR/repo" agents >/dev/null; sleep 1.5

# A workspace per git worktree (6.3)
WN=$($CLI list | wc -l | tr -d ' ')
mkdir -p "$DIR/repo/node_modules/pkg"; echo one > "$DIR/repo/node_modules/pkg/i.js"; echo node_modules/ >> "$DIR/repo/.git/info/exclude"
WT=$($CLI worktree feat-wt "$DIR/repo"); sleep 2
WM="$DIR/repo-worktrees/feat-wt/node_modules/pkg/i.js"
check "a new worktree starts with the repo's node_modules (42.0)" "$(cat "$WM")" "^one$"
echo two > "$WM"
check "...its own copy: changing it leaves the repo's alone" "$(cat "$DIR/repo/node_modules/pkg/i.js")|$(git -C "$DIR/repo-worktrees/feat-wt" status --porcelain | wc -l | tr -d ' ')" "^one|0$"
check "worktree makes a workspace" "$($CLI list | grep -c feat-wt)" 1
check "...in its own folder" "$(test -d "$DIR/repo-worktrees/feat-wt" && echo yes)" yes
check "...on that branch" "$(field 5)" "feat-wt"
check "...marked as a worktree" "$($CLI list --json)" '"worktree":true'
check "...grouped with its repo" "$($CLI list --json)" '"group":"repo"'
check "a second one for the same branch reuses the folder" "$($CLI worktree feat-wt "$DIR/repo" | grep -c error)" 0
$CLI key w cmd,shift >/dev/null
check "worktree outside git says so" "$($CLI worktree x /)" "error: not in a git repo"
$CLI select "$($CLI list | grep -n feat-wt | cut -d: -f1)" >/dev/null
check "worktree remove closes it" "$($CLI worktree-remove)" ok
check "...and removes the folder" "$(test -d "$DIR/repo-worktrees/feat-wt" && echo still || echo gone)" gone
check "...keeping the branch" "$(git -C "$DIR/repo" branch --list feat-wt | tr -d ' *')" feat-wt
mkdir -p "$DIR/cfg/jmux"; [ -f "$DIR/cfg/jmux/config" ] && cp "$DIR/cfg/jmux/config" "$DIR/cfg.keep"; printf 'worktree-copy = loose.txt, ../repo/node_modules, .env\n' >> "$DIR/cfg/jmux/config"
echo k=v > "$DIR/repo/.env"; echo .env >> "$DIR/repo/.git/info/exclude"; echo l > "$DIR/repo/loose.txt"; sleep 0.5
$CLI worktree feat-cp "$DIR/repo" >/dev/null; sleep 1.5
check "worktree-copy picks the files, and only ignored ones" "$(command ls -A "$DIR/repo-worktrees/feat-cp" | grep -E 'env|loose|node' | tr '\n' ' ')" "^.env $"
# A setup command, before the pane's own (46.0)
HERE=$PWD; inrepo() { (cd "$DIR/repo" && "$HERE/$CLI" worktree "$@"); }
check "worktree setup: none to start with" "$(inrepo setup)" "^no setup command"
check "...set for this repo" "$(inrepo setup 'echo made-$((40+6)) > .setup-ran')|$(inrepo setup)" "^new worktrees here run: echo.*|echo made"
SU=$($CLI worktree feat-su "$DIR/repo" --cmd 'echo then-$(cat .setup-ran) > .cmd-ran'); sleep 2
SP=$($CLI list --json | python3 -c "import json,sys; print([w['panes'][0]['id'] for w in json.load(sys.stdin) if w['id']=='$SU'][0])")
i=0; until [ -s "$DIR/repo-worktrees/feat-su/.cmd-ran" ] || [ $i -gt 60 ]; do sleep 0.25; i=$((i+1)); done
check "...runs in a new worktree, before its command" "$(cat "$DIR/repo-worktrees/feat-su/.cmd-ran")" "^then-made-46$"
rm -f "$DIR/repo-worktrees/feat-su/.setup-ran" "$DIR/repo-worktrees/feat-su/.cmd-ran"; $CLI close --workspace "$SU" --force >/dev/null
SU=$($CLI worktree feat-su "$DIR/repo"); sleep 1.5
check "...only when it's new, not when it's opened again" "$(test -e "$DIR/repo-worktrees/feat-su/.setup-ran" && echo ran || echo not)" "^not$"
$CLI close --workspace "$SU" --force >/dev/null; git -C "$DIR/repo" worktree remove --force "$DIR/repo-worktrees/feat-su"
check "...and off again" "$(inrepo setup off)|$(inrepo setup)" "^off|no setup command"
$CLI select "$($CLI list | grep -n feat-cp | cut -d: -f1)" >/dev/null; $CLI worktree-remove >/dev/null
rm -rf "$DIR/repo/node_modules" "$DIR/repo/.env" "$DIR/repo/loose.txt" "$DIR/cfg/jmux/config"; [ -f "$DIR/cfg.keep" ] && mv "$DIR/cfg.keep" "$DIR/cfg/jmux/config"
check "back to where we were" "$($CLI list | wc -l | tr -d ' ')" "$WN"

# Worktrees whose branch is merged: one merge commit, one squash merge, one still going, one brand new, one with changes
CR="$DIR/repo"; CW="$DIR/repo-worktrees"; HERE=$PWD; CG="git -c user.name=qa -c user.email=qa@localhost"
for b in cl-merged cl-squash cl-open cl-new cl-dirty; do $CLI worktree $b "$CR" >/dev/null; done; sleep 2
for b in cl-merged cl-squash cl-open cl-dirty; do echo $b > "$CW/$b/$b.txt"; git -C "$CW/$b" add $b.txt; (cd "$CW/$b" && $CG commit -qm $b); done
for b in cl-merged cl-dirty; do (cd "$CR" && $CG merge -q --no-ff -m "merge $b" $b); done
echo more > "$CW/cl-dirty/notes.txt"
printf '#!/bin/sh\ncase "$*" in *"--head cl-squash "*) echo "%s 7" ;; *"--head cl-open "*) echo "0000000 8" ;; esac\n' "$(git -C "$CR" rev-parse cl-squash)" > "$DIR/gh-merged"; chmod +x "$DIR/gh-merged"
clean() { (cd "$CR" && JMUX_GH="$DIR/gh-merged" "$HERE/$CLI" worktree clean "$@"); }
check "worktree clean -n only lists the merged ones" "$(clean -n | grep '^would' | cut -f2 | sort | tr '\n' ' ')|$(test -d "$CW/cl-merged" && echo there)" "^cl-dirty cl-merged cl-squash |there$"
CP=$($CLI list --json | python3 -c "import json,sys; print([w['panes'][0]['id'] for w in json.load(sys.stdin) if w.get('branch')=='cl-merged'][0])")
$CLI send 'sleep 120\n' "$CP" >/dev/null; sleep 1
check "...a command still running keeps its worktree" "$(clean | grep cl-merged)" "^kept.*something is running there$"
check "...the squash-merged one went, by its pull request" "$(test -d "$CW/cl-squash" && echo still || echo gone)|$($CLI list | grep -c cl-squash)" "^gone|0$"
$CLI agent working "$CP" >/dev/null
check "...so does an agent at work" "$(clean | grep cl-merged)" "^kept.*something is running there$"
$CLI agent idle "$CP" >/dev/null  # finished, and sitting at its prompt
CO=$(clean)
check "worktree clean removes a merged one whose agent is done, and closes its workspace" "$(printf '%s' "$CO" | grep cl-merged | cut -f1)|$(test -d "$CW/cl-merged" && echo still || echo gone)|$($CLI list | grep -c cl-merged)" "^removed|gone|0$"
check "...keeps uncommitted changes" "$(printf '%s' "$CO" | grep cl-dirty)|$(cat "$CW/cl-dirty/notes.txt")" "^kept.*uncommitted changes|more$"
check "...keeps unmerged and brand new ones" "$(printf '%s' "$CO" | grep 'not merged' | cut -f2 | sort | tr '\n' ' ')" "^cl-new cl-open $"
check "...and keeps every branch" "$(git -C "$CR" branch --list 'cl-*' | wc -l | tr -d ' ')" "^5$"
for b in cl-open cl-new cl-dirty; do $CLI close --workspace $b --force >/dev/null; git -C "$CR" worktree remove --force "$CW/$b"; done
check "back to where we were after the clean" "$($CLI list | wc -l | tr -d ' ')" "$WN"

# From a GitHub issue to an agent (43.0)
printf '#!/bin/sh\ncase "$*" in "issue view 12 "*) echo "Crash on launch; \\$(touch %s/pwned) '"'"'x'"'"' é" ;; "issue list"*) echo "12 OPEN Crash" ;; *) echo "no such issue" >&2; exit 1 ;; esac\n' "$DIR" > "$DIR/gh-issue"; chmod +x "$DIR/gh-issue"
printf '#!/bin/sh\necho "AGENT[$1]"; sleep 60\n' > "$DIR/issue-agent"; chmod +x "$DIR/issue-agent"
HERE=$PWD
check "jmux issues lists them" "$(JMUX_GH="$DIR/gh-issue" $CLI issues)" "^12 OPEN Crash$"
IW=$(cd "$DIR/repo" && JMUX_GH="$DIR/gh-issue" "$HERE/$CLI" issue '#12' --agent "$DIR/issue-agent"); sleep 2.5
check "jmux issue opens a worktree named after it" "$($CLI list --json | python3 -c "import json,sys; print([w['branch'] for w in json.load(sys.stdin) if w['id']=='$IW'])")" "issue-12-crash-on-launch-touch"
check "...with the agent told where to read it" "$($CLI read "$IW" --lines 200 | tr -d '\n')" "AGENT\[Work on GitHub issue #12 .*gh issue view 12 --comments"
check "...and nothing in the title runs" "$(test -e "$DIR/pwned" && echo ran || echo safe)" "^safe$"
check "an issue that isn't there is an error" "$(cd "$DIR/repo"; JMUX_GH="$DIR/gh-issue" "$HERE/$CLI" issue 99 2>&1)" "^no such issue$"
$CLI close --workspace "$IW" --force >/dev/null; git -C "$DIR/repo" worktree remove --force "$DIR"/repo-worktrees/issue-12-*

# Pins, colours, groups (6.2)
GN=$($CLI list | wc -l | tr -d ' ')
$CLI new /tmp gA >/dev/null; $CLI new /tmp gB >/dev/null; $CLI new /tmp gC >/dev/null; sleep 0.8
$CLI pin on gC >/dev/null
check "a pinned workspace moves to the top" "$($CLI list | head -1)" "gC"
check "...and remembers it" "$($CLI list --json)" '"pinned":true'
$CLI group api gA >/dev/null; $CLI group api 2 >/dev/null
check "a group gathers its workspaces together" "$($CLI list | sed -n 3p)" "gA"
check "group shows in json" "$($CLI list --json)" '"group":"api"'
$CLI color teal gB >/dev/null
check "colour shows in json" "$($CLI list --json)" '"color":"teal"'
check "an unknown colour is refused" "$($CLI color plaid gB)" "error"
# The top tab's right-click menu: the tick has to follow each pick, not stay where it first was
check "no colour: None is ticked" "$($CLI qa-menu Colour)" "Gray, None ✓"
$CLI qa-menu Colour Red >/dev/null; sleep 0.3
check "picking a colour from the menu sets it" "$($CLI list --json)" '"color":"red"'
check "...and ticks it" "$($CLI qa-menu Colour)" "^Red ✓, Orange, .*Gray, None$"
$CLI qa-menu Colour Blue >/dev/null; sleep 0.3
check "...and the tick moves with the next pick" "$($CLI qa-menu Colour)" "^Red, .*Blue ✓, .*None$"
$CLI qa-menu Colour None >/dev/null; sleep 0.3
check "...and None clears it" "$($CLI qa-menu Colour)" "^Red, .*None ✓$"
$CLI snapshot "$SHOTS/groups.png" >/dev/null
for w in gA gB gC; do $CLI select "$($CLI list | grep -n " $w " | cut -d: -f1)" >/dev/null; $CLI key w cmd,shift >/dev/null; done
check "back to where we were" "$($CLI list | wc -l | tr -d ' ')" "$GN"

# Search every pane (6.1)
$CLI new /tmp findme >/dev/null; sleep 0.8; $CLI send "echo needle-in-haystack-42\\n" >/dev/null; $CLI send "seq 1 200\\n" >/dev/null; sleep 1
$CLI select 1 >/dev/null
check "⌥⌘F finds text in another workspace" "$($CLI search "haystack-42")" "^needle-in-haystack-42 · findme"
check "...including scrollback" "$($CLI search "echo needle")" "echo needle-in-haystack-42"
$CLI search "needle-in-haystack-42" >/dev/null; $CLI palette-run >/dev/null; sleep 0.5
check "picking a match opens its workspace" "$($CLI list | grep '^ *[0-9]* \*')" "findme"
check "...scrolled to it" "$($CLI screen)" "needle-in-haystack-42"
$CLI key w cmd,shift >/dev/null

# Wait for text in a pane (44.0)
$CLI new /tmp waits >/dev/null; sleep 0.8; WP=$(field 1); $CLI select 1 >/dev/null
$CLI send 'sleep 1; echo "server ready on $((4000+242))"\n' "$WP" >/dev/null
check "wait --text returns the line once it shows up" "$($CLI wait "$WP" --text "ready on 4242" --timeout 10; echo "rc=$?")" "^server ready on 4242$"
check "...takes a workspace's name, and what's there already counts" "$($CLI wait waits --text "ready on 4242" --timeout 3)" "^server ready on 4242$"
check "...gives up after --timeout, saying so" "$($CLI wait "$WP" --text "never printed" --timeout 1 2>&1; echo "rc=$?")" "^rc=124$"
check "...and a pane that isn't there is an error" "$($CLI wait nowhere --text x --timeout 1 2>&1; echo "rc=$?")" "^jmux: error: no pane$"
$CLI close --workspace waits --force >/dev/null

# Saved layouts (45.0)
mkdir -p "$DIR/la/src" "$DIR/lb/src" "$DIR/lc"
$CLI new "$DIR/la" lay >/dev/null; sleep 0.8; $CLI split right >/dev/null; sleep 0.5
$CLI send "cd '$DIR/la/src'\n" >/dev/null; sleep 1; $CLI split down >/dev/null; sleep 0.5
lcwds() { $CLI list --json | python3 -c "import json,os,sys; b=os.path.realpath(sys.argv[2]); print(' '.join(os.path.relpath(os.path.realpath(p['cwd']), b) for w in json.load(sys.stdin) if w['id']==sys.argv[1] for p in w['panes']))" "$1" "$2"; }
check "layout save keeps a workspace" "$($CLI layout save trio)" "^saved trio: 3 panes$"
check "...without its sessions, and with folders it can move" "$(grep -c 'session\|scrollback\|agent' "$DIR/cfg/jmux/layouts/trio.json")|$(grep -c '"cwd" : "[.]' "$DIR/cfg/jmux/layouts/trio.json")" "^0|3$"
check "layout list names it" "$($CLI layout list)" "^trio$"
LO=$($CLI layout open trio "$DIR/lb"); sleep 1
check "layout open brings back the splits over another folder" "$(lcwds "$LO" "$DIR/lb")|$($CLI fractions)" "^. src src|0.500,0.500$"
$CLI close --workspace "$LO" --force >/dev/null
LO=$($CLI layout open trio "$DIR/lc"); sleep 1
check "...a folder that isn't there starts at the top" "$(lcwds "$LO" "$DIR/lc")" "^. . .$"
$CLI close --workspace "$LO" --force >/dev/null
check "an unknown layout says which are saved" "$($CLI layout open duo 2>&1; echo "rc=$?")" "^error: no layout called duo (saved: trio)$"
check "a name can't leave the layouts folder" "$($CLI layout save ../evil 2>&1)" "^error: a layout name can't"
check "layout remove forgets it" "$($CLI layout remove trio)|$($CLI layout list)" "^removed trio|$"
$CLI close --workspace lay --force >/dev/null

# Answering blocked agents from anywhere (5.3)
$CLI new /tmp decide >/dev/null; sleep 0.8; DP=$(field 1); $CLI select 1 >/dev/null
$CLI agent blocked "$DP" >/dev/null
check "waiting lists the blocked agent" "$($CLI waiting)" "$DP	decide"
check "allow answers it" "$($CLI allow "$DP")" ok
check "...and it goes back to work" "$($CLI agent "" "$DP")" working
check "allow on an agent that isn't waiting refuses" "$($CLI allow "$DP")" "not waiting"
$CLI agent blocked "$DP" >/dev/null
check "deny leaves it idle" "$($CLI deny "$DP" >/dev/null; $CLI agent "" "$DP")" idle
$CLI send '\003' "$DP" >/dev/null; sleep 0.5  # clear the keys allow/deny left on the shell's line
$CLI agent blocked "$DP" >/dev/null; $CLI reply "$DP" "echo reply-typed" >/dev/null; sleep 0.8
check "reply types the answer" "$($CLI read "$DP" --lines 6)" "^reply-typed"
check "nothing waits after that" "[$($CLI waiting)]" "^\[\]$"
$CLI select "$($CLI list | grep -n decide | cut -d: -f1)" >/dev/null; $CLI key w cmd,shift >/dev/null
