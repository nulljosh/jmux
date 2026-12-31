# The terminal itself: workspaces, panes, keys, browser pane, review, worktrees, search.
# Run by qa.sh, which sources qa/setup.sh and starts a fresh jmux first.

check "socket ping" "$($CLI ping)" pong
check "one workspace at launch" "$($CLI list | wc -l | tr -d ' ')" 1
$CLI send 'cd /tmp && clear\n' >/dev/null; sleep 1.5
check "OSC 7 cwd tracking" "$(field 4)" /tmp
check "cwd label follows cd" "$($CLI list | head -1)" tmp
git init -q -b main "$DIR/repo" && git -C "$DIR/repo" -c user.name=qa -c user.email=qa@example.invalid commit -q --allow-empty -m init
$CLI send "printf 'y%.0s' \$(seq 45); echo\\n" >/dev/null; sleep 0.8
$CLI split right >/dev/null; sleep 0.5; $CLI key '[' cmd >/dev/null
check "splitting keeps the old pane's text" "$($CLI screen)" "^yyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyy$"
$CLI key w cmd >/dev/null
$CLI new "$DIR/repo" agents >/dev/null
check "new workspace" "$($CLI list | wc -l | tr -d ' ')" 2
sleep 1.5
check "git branch in sidebar" "$(field 5)" main
$CLI send "touch .qa-dirty-probe\\n" >/dev/null; sleep 1.2
check "dirty marker after a change" "$(field 9)" true
$CLI send "rm .qa-dirty-probe\\n" >/dev/null; sleep 1.2
check "clean again after revert" "$(field 9)" false
$CLI send "git checkout -q -b feat-qa\\n" >/dev/null; sleep 1.5
check "pull request on a feature branch" "$(field 10)" "#42 OPEN"
$CLI snapshot "$SHOTS/pr.png" >/dev/null
$CLI send "git checkout -q main\\n" >/dev/null; sleep 1.2
check "no PR chip on main" "[$(field 10)]" "[]"
$CLI split right >/dev/null; $CLI split down >/dev/null
check "split panes" "$(field 2)" 3
check "split fractions halve" "$($CLI fractions)" "0.500,0.500"
$CLI zoom >/dev/null
check "zoom on" "$(field 7)" true
$CLI zoom >/dev/null
check "zoom off" "$(field 7)" false

# Ports: a listener started in a pane shows up on its workspace
P=$(field 1)
NPORT=$((30000 + $$ % 9000))  # not a fixed port: something else on the machine may hold it
$CLI send "nc -l $NPORT\\n" "$P" >/dev/null; sleep 5.5
check "listening port detected" "$(field 6)" $NPORT
$CLI send '\003' "$P" >/dev/null

# Notifications from a background workspace
$CLI select 1 >/dev/null
$CLI send "printf '\\033]777;notify;Claude;Needs input\\007'\\n" "$P" >/dev/null; sleep 1
check "OSC 777 marks unread" "$($CLI list | sed -n 2p)" "● 1"
$CLI send "printf '\\033]9;Build finished\\007'\\n" "$P" >/dev/null; sleep 1
check "OSC 9 recorded" "$($CLI notes | head -1)" "Build finished"
echo '{"message":"Claude needs your permission"}' | JMUX_PANE_ID=$P $CLI claude-hook
check "claude-hook" "$($CLI notes | head -1)" "Claude needs your permission"
check "claude-hook marks the pane blocked" "$($CLI agent "" "$P")" blocked
check "blocked shows in list" "$($CLI list | sed -n 2p)" "blocked"
echo '{"hook_event_name":"UserPromptSubmit"}' | JMUX_PANE_ID=$P $CLI claude-hook
check "prompt submit marks it working" "$($CLI agent "" "$P")" working
echo '{"hook_event_name":"Stop"}' | JMUX_PANE_ID=$P $CLI claude-hook
check "stop marks it idle" "$($CLI agent "" "$P")" idle
$CLI notes >/dev/null; $CLI agent blocked "$P" >/dev/null
check "jmux agent sets a state" "$($CLI agent "" "$P")" blocked
$CLI agent off "$P" >/dev/null
check "jmux agent off clears it" "$($CLI agent "" "$P")" off
$CLI agent working "$P" >/dev/null; ( sleep 1.5; $CLI agent blocked "$P" >/dev/null ) &
check "wait returns when the agent needs you" "$($CLI wait "$P")" blocked
check "wait --timeout gives up" "$($CLI agent working "$P" >/dev/null; r=$($CLI wait "$P" --until idle --timeout 1); echo "$r $?")" "working 124"
$CLI agent idle "$P" >/dev/null
check "wait on a workspace number" "$($CLI wait 2 --until idle --timeout 3)" idle
check "wait on a missing pane fails" "$($CLI wait no-such-pane 2>&1)" "no pane"
$CLI agent off "$P" >/dev/null
check "notes list has 5 (nc listener and Stop hook too)" "$($CLI notes | wc -l | tr -d ' ')" 5
$CLI send "sleep 3\\n" "$P" >/dev/null; sleep 4.5
check "long command finishing rings" "$($CLI notes | head -1)" "Finished in 3s"
$CLI snapshot "$SHOTS/notify.png" >/dev/null
$CLI send "echo read-probe-1\\n" "$P" >/dev/null; sleep 0.8
check "read prints another pane by id" "$($CLI read "$P" --lines 80)" "read-probe-1"
check "read --lines limits it" "$($CLI read "$P" --lines 2 | wc -l | tr -d ' ')" 2
$CLI status "running migrations" "$P"; $CLI progress 50% "$P"
check "status in list --json" "$($CLI list --json)" '"status":"running migrations"'
check "progress in list --json" "$($CLI list --json)" '"progress":0.5'
$CLI agent blocked "$P" >/dev/null
check "a blocked agent shows its status" "$($CLI list --json)" '"agent":"blocked"'
$CLI snapshot "$SHOTS/agent.png" >/dev/null
JMUX_PANE_ID=$P $CLI log "quiet note"
check "log adds a quiet note" "$($CLI notes | head -1)" "quiet note"
$CLI agent off "$P" >/dev/null
check "agent off clears status and progress" "$($CLI list --json | grep -c running.migrations)" 0
$CLI agent idle "$P" >/dev/null
check "msg to an idle agent is typed now" "$($CLI msg "$P" 'sleep 1.5; echo msg-typed-ok')" delivered
check "delivering marks it working" "$($CLI agent "" "$P")" working
sleep 2.5
check "the idle agent got the text" "$($CLI read "$P" --lines 5)" "msg-typed-ok"
$CLI agent working "$P" >/dev/null
check "msg to a working agent queues" "$($CLI msg "$P" 'review the diff')" queued
check "inbox shows it queued" "$($CLI inbox "$P" | tail -1)" "^queued"
check "queued count in list --json" "$($CLI list --json)" '"queued":1'
check "Stop hook hands the message over" "$(echo '{"hook_event_name":"Stop"}' | JMUX_PANE_ID=$P $CLI claude-hook)" '"decision":"block".*review the diff'
check "...and keeps the agent working" "$($CLI agent "" "$P")" working
check "inbox shows it delivered" "$($CLI inbox "$P" | tail -1)" "^delivered"
check "Stop with nothing queued goes idle" "$(echo '{"hook_event_name":"Stop"}' | JMUX_PANE_ID=$P $CLI claude-hook; $CLI agent "" "$P")" "^idle$"
check "msg to a pane with no agent only queues" "$($CLI agent off "$P" >/dev/null; $CLI msg "$P" 'ls')" queued
check "msg to a missing pane fails" "$($CLI msg no-such-pane hi)" "no pane"
$CLI jump >/dev/null
check "jump to unread selects ws 2" "$($CLI list | sed -n 2p | cut -c3)" "*"
check "jump focused the ringing pane" "$(field 1)" "$P"

# Command palette (⇧⌘P)
check "palette fuzzy match" "$($CLI palette "splt rght")" "^Split Right"
check "palette finds workspaces" "$($CLI palette "agents")" "^agents"
$CLI palette "split down" >/dev/null; $CLI palette-snapshot "$SHOTS/palette.png" >/dev/null
BEFORE=$(field 2); $CLI palette-run >/dev/null; sleep 0.3
check "palette runs the action" "$(field 2)" "$((BEFORE + 1))"
$CLI key w cmd >/dev/null
check "⇧⌘P opens it" "$($CLI key p cmd,shift >/dev/null; $CLI palette-close)" ok

# Layout + names survive a relaunch
check "before the relaunch: workspace 2 is selected, with 3 panes" "$($CLI list | sed -n 2p | cut -c3) $(field 2)" "* 3"
R=$(field 1)
echo '{"hook_event_name":"UserPromptSubmit","session_id":"abc-123"}' | JMUX_PANE_ID=$R $CLI claude-hook
check "a prompt saves how to resume the session" "$($CLI list --json)" '"resume":"claude --resume abc-123"'
$CLI send "echo scrollback-probe\\n" "$R" >/dev/null; sleep 0.6
$CLI agent working "$R" >/dev/null; $CLI resume-cmd "echo resumed-ok" "$R" >/dev/null
$CLI rename "api server" >/dev/null
$CLI quit >/dev/null; sleep 1; kill $PID 2>/dev/null; sleep 0.3
launch
check "restore: 2 workspaces" "$($CLI list | wc -l | tr -d ' ')" 2
check "restore: name kept" "$($CLI list | sed -n 2p)" "api server"
check "restore: selected ws kept" "$($CLI list | sed -n 2p | cut -c3)" "*"
check "restore: 3 panes" "$(field 2)" 3
check "restore: fractions" "$($CLI fractions)" "0.500,0.500"
sleep 1.5
check "restore: scrollback comes back" "$($CLI read --lines 200)" "scrollback-probe"
check "restore: the agent resumes" "$($CLI read --lines 200)" "^resumed-ok"
$CLI agent off "$($CLI state | cut -f1)" >/dev/null

# Real key events: typing into the terminal and menu shortcuts
$CLI type "echo typed-ok\\r" >/dev/null; sleep 0.8
check "keyDown reaches the shell" "$($CLI screen)" "^typed-ok"
check "⌘N new workspace" "$($CLI key n cmd >/dev/null; $CLI list | wc -l | tr -d ' ')" "3"
check "⌘W closes last pane → closes workspace" "$($CLI key w cmd >/dev/null; $CLI list | wc -l | tr -d ' ')" "2"
$CLI select 2 >/dev/null
check "⌘B hides sidebar" "$($CLI key b cmd >/dev/null; sleep 0.5; $CLI sidebar)" collapsed
check "⌥⌘- leaves a hidden sidebar hidden" "$($CLI key - cmd,opt >/dev/null; sleep 0.5; $CLI sidebar)" collapsed
# With no sidebar to type in, ⇧⌘R asks in a small prompt at the top
WAS=$($CLI list --json | python3 -c "import json,sys; print(next(w['name'] for w in json.load(sys.stdin) if w['selected']))")
$CLI key r cmd,shift >/dev/null; sleep 0.5; $CLI palette-snapshot "$SHOTS/rename.png" >/dev/null
check "⇧⌘R with the sidebar hidden opens a prompt" "$($CLI palette-type "  renamed up top ")" "^ok$"
$CLI palette-run >/dev/null; sleep 0.3
check "...and return renames the workspace" "$($CLI list --json)" '"name":"renamed up top"'
check "...and closes it" "$($CLI palette-type x)" "^closed$"
$CLI key r cmd,shift >/dev/null; sleep 0.3; $CLI palette-close >/dev/null
check "...and closing it keeps the name" "$($CLI list --json)" '"name":"renamed up top"'
$CLI rename "$WAS" >/dev/null
$CLI key b cmd >/dev/null; sleep 0.5
$CLI key r cmd,shift >/dev/null; sleep 0.3
check "with the sidebar showing, ⇧⌘R edits the name there" "$($CLI palette-type x)" "^closed$"
# The sidebar's width: four set widths by key, anything in between by dragging its edge
check "⌥⌘= makes the sidebar wider" "$($CLI key = cmd,opt >/dev/null; sleep 0.3; $CLI sidebar-width)" "^340$"
check "...and wider again, then it stops" "$($CLI key = cmd,opt >/dev/null; $CLI key = cmd,opt >/dev/null; sleep 0.3; $CLI sidebar-width)" "^460$"
$CLI snapshot "$SHOTS/sidebar-wide.png" >/dev/null
check "dragging its edge sets any width" "$($CLI qa-drag-sidebar 300 >/dev/null; sleep 0.3; $CLI sidebar-width)" "^30[01]$"
check "⌥⌘- goes down to the next set width" "$($CLI key - cmd,opt >/dev/null; sleep 0.3; $CLI sidebar-width)" "^252$"
$CLI key - cmd,opt >/dev/null; sleep 0.3; $CLI snapshot "$SHOTS/sidebar-narrow.png" >/dev/null
check "...and to the narrowest" "$($CLI sidebar-width)" "^190$"
# In a small window the terminals keep 200 points, however wide the sidebar is asked to be
$CLI qa-size 600 500 >/dev/null; sleep 0.3
for _ in 1 2 3 4; do $CLI key = cmd,opt >/dev/null; done; sleep 0.3
check "a wide sidebar leaves the terminals room in a small window" "$($CLI sidebar-width)" "^\(39[0-9]\|400\)$"
$CLI qa-size 1200 760 >/dev/null; $CLI key b cmd >/dev/null; sleep 0.6
$CLI key = cmd,opt >/dev/null; $CLI key = cmd,opt >/dev/null; sleep 0.3
check "a quick double press on a hidden sidebar opens it, then widens it" "$($CLI sidebar-width)" "^460$"
$CLI key - cmd,opt >/dev/null; $CLI key - cmd,opt >/dev/null; $CLI key - cmd,opt >/dev/null; sleep 0.3
$CLI key = cmd,opt >/dev/null
check "⌘D splits" "$($CLI key d cmd >/dev/null; field 2)" "4"
check "⇧⌘↩ zooms" "$($CLI key '\r' cmd,shift >/dev/null; field 7)" "true"
$CLI key '\r' cmd,shift >/dev/null
check "⌘1 selects first" "$($CLI key 1 cmd >/dev/null; $CLI list | head -1 | cut -c3)" "*"
check "⇧⌘] next workspace" "$($CLI key '}' cmd >/dev/null; $CLI list | sed -n 2p | cut -c3)" "*"
$CLI select 2 >/dev/null
F0=$(field 1); $CLI key '[' cmd >/dev/null
check "⌘[ moves to the previous pane, not workspace" "$($CLI list | sed -n 2p | cut -c3)|$([ "$(field 1)" != "$F0" ] && echo moved)" "*|moved"
$CLI select 2 >/dev/null; $CLI key w cmd >/dev/null
check "⌘W closes one pane" "$(field 2)" 3

# Workspaces that run a command
$CLI new /tmp cmdtest --cmd "echo started-by-jmux" >/dev/null; sleep 1.5
check "new --cmd runs the command" "$($CLI screen)" "^started-by-jmux"
$CLI key w cmd,shift >/dev/null
$CLI ssh qa-host.invalid >/dev/null; sleep 1.5
check "ssh workspace named for the host" "$($CLI list)" "qa-host.invalid"
i=0; until grep -q qa-host.invalid "$DIR/ssh-hosts.log" 2>/dev/null || [ $i -gt 20 ]; do sleep 0.25; i=$((i+1)); done
check "ssh workspace runs ssh" "$(tail -1 "$DIR/ssh-hosts.log" 2>/dev/null)" "^qa-host.invalid$"
$CLI key w cmd,shift >/dev/null
check "back to 2 workspaces" "$($CLI list | wc -l | tr -d ' ')" 2
$CLI select 2 >/dev/null

# Tabs inside a pane
$CLI select 1 >/dev/null
check "⌘T opens a tab" "$($CLI key t cmd >/dev/null; $CLI tabs)" "2	1"
$CLI tab >/dev/null
check "a third tab" "$($CLI tabs)" "3	2"
check "⌃⇥ wraps to the first tab" "$($CLI key '\t' ctrl >/dev/null; $CLI tabs)" "3	0"
$CLI key w cmd >/dev/null; $CLI key w cmd >/dev/null
check "closing tabs collapses the stack" "$($CLI tabs)" "0"

# Browser pane (port chips open in it)
mkdir -p "$DIR/www"; printf '<title>jmuxqa</title><h1>ok</h1>' > "$DIR/www/index.html"
WPORT=$((40000 + $$ % 20000))
(cd "$DIR/www" && exec python3 -m http.server $WPORT >/dev/null 2>&1) & WPID=$!
answers $WPORT
$CLI select 1 >/dev/null
before=$($CLI panes | wc -l | tr -d ' ')
$CLI browse $WPORT >/dev/null
for i in 1 2 3 4 5 6 7 8 9 10; do $CLI web | grep -q jmuxqa && break; sleep 0.5; done
check "browse opens a browser pane" "$($CLI panes | wc -l | tr -d ' ')" "$((before + 1))"
check "browser pane loads the page" "$($CLI web)" "localhost:$WPORT	jmuxqa"
$CLI browse $WPORT >/dev/null
check "browsing the same port reuses the pane" "$($CLI panes | wc -l | tr -d ' ')" "$((before + 1))"
$CLI snapshot "$SHOTS/browser.png" >/dev/null
$CLI key w cmd >/dev/null
check "⌘W closes the browser pane" "$($CLI web | grep -c localhost)" "0"
kill $WPID 2>/dev/null

# Pane keys, last workspace, close guard, reopen (4.8)
N=$($CLI list | wc -l | tr -d ' ')
$CLI new /tmp keys >/dev/null; sleep 0.8
A=$(field 1); B=$($CLI split right); sleep 0.5
check "⌥⌘← focuses the pane to the left" "$($CLI key left cmd,opt >/dev/null; field 1)" "$A"
check "⌥⌘→ focuses the pane to the right" "$($CLI key right cmd,opt >/dev/null; field 1)" "$B"
check "⌃⌘→ widens the focused pane" "$($CLI key right cmd,ctrl >/dev/null; $CLI fractions)" "0.450,0.550"
check "⌃⌘← narrows it again" "$($CLI key left cmd,ctrl >/dev/null; $CLI fractions)" "0.500,0.500"
$CLI select 1 >/dev/null; $CLI select "$((N + 1))" >/dev/null 2>&1
KEYS=$($CLI list | grep -n keys | cut -d: -f1); $CLI select "$KEYS" >/dev/null; $CLI select 1 >/dev/null
check "⌃⌘L goes back to the last workspace" "$($CLI key l cmd,ctrl >/dev/null; $CLI list | grep '^ *[0-9]* \*')" "keys"
$CLI agent working "$B" >/dev/null
$CLI key w cmd >/dev/null
check "⌘W on a working agent asks first" "$(field 2)" 2
check "...with a hint" "$($CLI flash)" "working"
check "a second ⌘W closes it" "$($CLI key w cmd >/dev/null; field 2)" 1
check "⌘Z reopens the closed pane" "$($CLI key z cmd >/dev/null; sleep 0.5; field 2)" 2
check "...in its folder" "$(field 4)" "tmp"
$CLI key w cmd,shift >/dev/null
check "⇧⌘W closes the workspace" "$($CLI list | wc -l | tr -d ' ')" "$N"
check "⌘Z brings the workspace back" "$($CLI key z cmd >/dev/null; sleep 0.5; $CLI list | grep -c keys)" 1
$CLI key w cmd,shift >/dev/null

# Agent hooks setup (temp files, never the real ~/.claude)
HC="$DIR/claude/settings.json"; XC="$DIR/codex/config.toml"; mkdir -p "$DIR/claude" "$DIR/codex"
printf '{"model":"opus","hooks":{"Stop":[{"hooks":[{"type":"command","command":"say done"}]}]}}' > "$HC"
printf '[profiles.x]\nmodel = "o3"\n' > "$XC"
check "hooks status before setup" "$($CLI hooks --claude "$HC" --codex "$XC" | head -1)" "not installed"
check "hooks setup adds five" "$($CLI hooks setup --claude "$HC" --codex "$XC" | head -1)" "added 5 hooks"
check "setup keeps your other hooks" "$(grep -c 'say done' "$HC")" 1
check "setup keeps your other settings" "$(grep -c '"model"' "$HC")" 1
check "setup keeps a backup" "$(test -f "$HC.jmux-backup" && echo yes)" yes
check "setup twice changes nothing" "$($CLI hooks setup --claude "$HC" --codex "$XC" | head -1)" "already set up"
check "codex notify goes above any table" "$(head -1 "$XC")" "^notify = "
check "hooks status after setup" "$($CLI hooks --claude "$HC" --codex "$XC" | cut -f2 | tr '\n' ' ')" "^installed installed"
check "remove takes out only jmux" "$($CLI hooks remove --claude "$HC" | head -1)" "removed 5"
check "...leaving the other hook" "$(grep -c 'say done' "$HC") $(grep -c 'claude-hook' "$HC")" "1 0"
Q=$(field 1)
JMUX_PANE_ID=$Q $CLI codex-hook '{"type":"agent-turn-complete","last-assistant-message":"Refactor done"}'
check "codex-hook rings with its last message" "$($CLI notes | head -1)" "Refactor done"
check "codex-hook marks the agent idle" "$($CLI agent "" "$Q")" idle
$CLI agent off "$Q" >/dev/null

# ⌘-click links, image paste, OSC 9;4 progress (4.9)
mkdir -p "$DIR/links/sub"; echo x > "$DIR/links/a.swift"
Q=$(field 1)
$CLI send "cd $DIR/links\\n" "$Q" >/dev/null; sleep 1
check "⌘-click file:line opens the file" "$($CLI open-link a.swift:12 "$Q")" "^file .*links/a.swift:12$"
check "⌘-click a folder opens Finder" "$($CLI open-link sub "$Q")" "^folder .*links/sub$"
check "⌘-click a missing path does nothing" "$($CLI open-link nope.txt "$Q")" "^missing"
check "⌘-click a web URL goes to the browser" "$($CLI open-link https://example.com/x "$Q")" "^url https://example.com/x$"
mkdir -p "$DIR/cfg/jmux"; printf 'editor = code -g {file}:{line}\n' > "$DIR/cfg/jmux/config"
check "editor from the config gets file and line" "$($CLI open-link a.swift:7 "$Q")" "^editor code -g '.*a.swift':7$"
rm -f "$DIR/cfg/jmux/config"
PANES=$(field 2)
check "⌘-click a localhost URL opens a browser pane" "$($CLI open-link "http://localhost:$((WPORT + 1))/" "$Q")" "^browser http://localhost"
check "...beside the terminal" "$(field 2)" "$((PANES + 1))"
$CLI key w cmd >/dev/null
IMG=$($CLI paste-test)
check "pasting an image gives a PNG path" "$IMG" "pastes/paste-.*\.png $"
check "...and the PNG is on disk" "$(test -s "${IMG% }" && echo yes)" yes
$CLI send "printf '\\033]9;4;1;50\\007'\\n" "$Q" >/dev/null; sleep 0.8
check "OSC 9;4 sets the progress bar" "$($CLI list --json)" '"progress":0.5'
$CLI send "printf '\\033]9;4;0\\007'\\n" "$Q" >/dev/null; sleep 0.8
check "OSC 9;4;0 clears it" "$($CLI list --json | grep -c progress)" 0

# Prompt marks, ⌘K (4.10)
$CLI new /tmp marks >/dev/null; sleep 1
$CLI send "PS1='$ '; clear\\n" >/dev/null; sleep 0.6   # a runner's long hostname would wrap the prompt
$CLI send "true\\n" >/dev/null; sleep 0.6; $CLI send "echo before-marks\\n" >/dev/null; sleep 0.6
$CLI send "seq 1 300\\n" >/dev/null; sleep 1.2
check "⌘↑ jumps to the last prompt" "$($CLI key up cmd >/dev/null; sleep 0.3; $CLI top-row)" "seq 1 300"
check "⌘↑ again goes one further back" "$($CLI key up cmd >/dev/null; sleep 0.3; $CLI top-row)" "echo before-marks"
check "⌘↓ comes back down" "$($CLI key down cmd >/dev/null; sleep 0.3; $CLI top-row)" "seq 1 300"
check "⌘K clears the scrollback" "$($CLI key k cmd >/dev/null; sleep 0.8; t=$($CLI read --lines 400); n=$(printf '%s\n' "$t" | wc -l); printf '%s' "$t" | grep -q -e '^300$' -e error || [ "$n" -ge 4 ] && echo "left: $n lines" || echo yes)" yes
$CLI key w cmd,shift >/dev/null

# Browser automation for agents (8.0)
$CLI new /tmp web >/dev/null; sleep 0.8
BP=$($CLI browser open "$DIR/page.html")
check "browser open waits for the page and names its pane" "$BP" "^[0-9A-F-]\{36\}$"
SNAP=$($CLI browser snapshot)
check "snapshot has the title and headings" "$SNAP" 'heading 1 "Sign in"'
check "...and controls with refs" "$SNAP" '^e[0-9]* button "Press me"'
check "...labelled text fields" "$SNAP" '^e[0-9]* textbox "Email" value=""'
check "...and links with targets" "$SNAP" 'link "Next page" → #next'
REF=$(printf '%s\n' "$SNAP" | sed -n 's/^\(e[0-9]*\) textbox "Email".*/\1/p')
check "fill by ref types into the field" "$($CLI browser fill "$REF" 'qa@example.invalid')" "^ok$"
check "...and the page sees the input event" "$($CLI browser eval "document.getElementById('echo').textContent")" "^echo: qa@example.invalid$"
check "click by visible text" "$($CLI browser click 'Press me')" "^ok$"
check "...runs the page's handler" "$($CLI browser eval "document.getElementById('out').textContent")" "^clicked qa@example.invalid$"
check "click by css selector" "$($CLI browser click '#go')" "^ok$"
check "eval returns values as JSON" "$($CLI browser eval '({a: 1 + 2, b: [true]})')" '^{"a":3,"b":\[true\]}$'
check "eval reports page errors" "$($CLI browser eval 'nope.x')" "^error: .*nope"
check "console keeps the page's log" "$($CLI browser console)" "pressed 42"
check "...with levels" "$($CLI browser console)" "^warn	page loaded"
$CLI browser console --clear >/dev/null
check "console --clear empties it" "$($CLI browser console)" ""
check "wait text waits for it to appear" "$($CLI browser reload >/dev/null; $CLI browser wait text 'later text' --timeout 5)" "^ok$"
check "wait gives up after --timeout" "$($CLI browser wait selector '#never' --timeout 1; echo "rc=$?")" "timed out.*rc=1\|rc=1"
check "a missing target is an error" "$($CLI browser click 'no such thing at all')" "^error: nothing matches"
check "url" "$($CLI browser url)" "page.html"
$CLI browser screenshot "$SHOTS/browser-shot.png" >/dev/null
check "screenshot writes a png" "$(file -b "$SHOTS/browser-shot.png" | cut -c1-3)" "PNG"
$CLI snapshot "$SHOTS/browser.png" >/dev/null
check "other commands still answer while a page is busy" "$( ($CLI browser eval 'new Promise(r => setTimeout(() => r(1), 1500))' >/dev/null &) ; sleep 0.2; $CLI ping)" "pong"
sleep 1.5
$CLI key w cmd,shift >/dev/null
check "no browser pane is a clear error" "$($CLI browser snapshot --pane 1)" "^error: no browser pane"

# tmux stand-in: Claude Code teammates as native splits (7.2)
mkdir -p "$DIR/cfg/jmux"; printf 'tmux = true\n' > "$DIR/cfg/jmux/config"
$CLI new /tmp tm >/dev/null; sleep 1
$CLI send 'echo "tp=$TMUX_PANE tx=${TMUX%%,*} tm=$(command -v tmux)"\n' >/dev/null; sleep 0.8
check "tmux = true gives panes \$TMUX_PANE" "$($CLI read --lines 10)" "^tp=%[0-9]"
check "...and a tmux on the PATH that is jmux's" "$($CLI read --lines 10 | tr -d '\n')" "tm=.*tmux-shim/tmux"
TMX=build/jmux.app/Contents/Resources/tmux-shim/tmux
LEAD=$($CLI read --lines 10 | sed -n 's/^tp=\(%[0-9]*\).*/\1/p' | tail -1)
tx() { TMUX_PANE=$LEAD $TMX "$@"; }
check "tmux -V" "$(tx -V)" "^tmux 3"
check "display-message -p #{pane_id}" "$(tx display-message -p '#{pane_id}')" "^$LEAD$"
check "...session and window" "$(tx display-message -p '#{session_name}:#{window_index} #{window_name}')" "^jmux:[0-9]* tm$"
NEW=$(tx split-window -h -t "$LEAD" -P -F '#{pane_id}'); sleep 1
check "split-window makes a jmux split and prints its id" "$NEW" "^%[0-9]*$"
check "...in the same workspace" "$($CLI list --json | python3 -c "import json,sys; print([len(w['panes']) for w in json.load(sys.stdin) if w['name']=='tm'][0])")" "^2$"
check "list-panes lists both" "$(tx list-panes -F '#{pane_id}' | wc -l | tr -d ' ')" 2
tx send-keys -t "$NEW" 'echo teammate-$((40+2))' Enter; sleep 0.8
check "send-keys types into the teammate" "$(tx capture-pane -p -t "$NEW")" "teammate-42"
tx respawn-pane -k -t "$NEW" -e QA_TEAM=blue -e "QA_NOTE=it's ok" 'echo "team=$QA_TEAM note=$QA_NOTE"'
i=0; until tx capture-pane -p -t "$NEW" | grep -q "team=blue" || [ $i -gt 30 ]; do sleep 0.2; i=$((i+1)); done  # slow CI runners
check "respawn-pane runs a command there, with -e env" "$(tx capture-pane -p -t "$NEW")" "team=blue note=it's ok"
tx select-pane -t "$NEW" -T "researcher"
check "select-pane -T names the pane" "$(tx display-message -p -t "$NEW" '#{pane_title}')" "^researcher$"
check "layout and style commands are accepted" "$(tx select-layout main-vertical; tx set-option -p pane-border-style fg=blue; tx resize-pane -t "$NEW" -x 30%; echo ok)" "^ok$"
check "commands chain with ;" "$(tx display-message -p a \; display-message -p b | tr '\n' ' ')" "^a b $"
check "an unknown command fails like tmux" "$(tx frobnicate 2>&1; echo "rc=$?")" "rc=1"
check "a bad target fails" "$(tx send-keys -t %9999 x 2>&1; echo "rc=$?")" "rc=1"
$CLI snapshot "$SHOTS/tmux.png" >/dev/null
tx kill-pane -t "$NEW"; sleep 0.5
check "kill-pane closes the split" "$(tx list-panes -F '#{pane_id}' | wc -l | tr -d ' ')" 1
$CLI key w cmd,shift >/dev/null; rm -f "$DIR/cfg/jmux/config"
$CLI new /tmp plain >/dev/null; sleep 1; $CLI send 'echo "tp=[$TMUX_PANE]"\n' >/dev/null; sleep 0.6
check "without tmux = true there is no \$TMUX_PANE" "$($CLI read --lines 10)" "^tp=\[\]"
$CLI key w cmd,shift >/dev/null

# Markdown and file preview (7.1)
PV="$DIR/pv"; mkdir -p "$PV"
cat > "$PV/README.md" <<'MD'
# Hello preview
Some **bold**, *soft* and `code <tag>` with a [link](https://example.com).
- [x] done
- [ ] todo
| a | b |
|---|---|
| 1 | 2 |
```sh
echo "<hi>"
```
MD
printf 'let x = 1\n' > "$PV/main.swift"
$CLI new "$PV" pv >/dev/null; sleep 0.8
PP=$($CLI preview "$PV/README.md"); sleep 1.2
PH=$(ls -t "$DIR"/preview/*.html | head -1)
check "preview renders markdown headings" "$(cat "$PH")" '<h1 id="hello-preview">Hello preview</h1>'
check "...bold, emphasis and links" "$(cat "$PH")" '<strong>bold</strong>, <em>soft</em>.*<a href="https://example.com">link</a>'
check "...code spans escaped" "$(cat "$PH")" '<code>code &lt;tag&gt;</code>'
check "...task lists" "$(cat "$PH")" 'type=checkbox checked disabled>done'
check "...tables" "$(cat "$PH")" '<table class=md><tr><th>a</th><th>b</th></tr><tr><td>1</td>'
check "...fenced code escaped" "$(cat "$PH")" 'echo &quot;&lt;hi&gt;&quot;'
printf '# Changed on disk\n' > "$PV/README.md"; sleep 2
check "saving the file refreshes the preview" "$(cat "$PH")" "Changed on disk"
$CLI snapshot "$SHOTS/preview.png" >/dev/null
$CLI select "$($CLI list | grep -n ' pv ' | cut -d: -f1)" >/dev/null
PT=$($CLI list --json | python3 -c "import json,sys; print([p['id'] for w in json.load(sys.stdin) if w['name']=='pv' for p in w['panes']][0])")
check "⌘-click a .md file opens the preview" "$($CLI open-link README.md "$PT")" "^preview .*pv/README.md$"
check "⌘-click a source file still goes to its app" "$($CLI open-link main.swift "$PT")" "^file .*main.swift$"
check "preview of a text file numbers its lines" "$($CLI preview "$PV/main.swift" >/dev/null; sleep 0.8; cat "$(ls -t "$DIR"/preview/*.html | head -1)")" "<td class=n>1</td><td class=code>let x = 1</td>"
# Files pane (40.0)
FB="$DIR/fb"; mkdir -p "$FB/src"; (cd "$FB" && git init -q && printf 'a\n' > kept.txt && printf 'a\n' > edited.txt && printf 'x\n' > src/in.txt && printf 'skip.log\n' > .gitignore && git add . && git -c user.name=qa -c user.email=qa@example.invalid commit -qm one && printf 'b\n' >> edited.txt && printf 'n\n' > 'new <b>.txt' && printf 'l\n' > skip.log)
FP=$($CLI files "$FB"); sleep 1.2
FN='[...document.querySelectorAll(".files button")].map(b=>b.innerText.replace(/\s+/g," ").trim()).join("|")'
check "jmux files lists folders first, with git state" "$($CLI browser eval "$FN" --pane "$FP")" '^\.\./|src/|\.gitignore|edited.txt M|kept.txt|new <b>.txt new|skip.log$'
$CLI browser eval 'var q=document.querySelector(".files input");q.value="kep";q.oninput();1' --pane "$FP" >/dev/null
check "...filters as you type" "$($CLI browser eval '[...document.querySelectorAll(".files button")].filter(b=>!b.hidden).map(b=>b.dataset.name).join()' --pane "$FP")" '^\.\.,kept.txt$'
$CLI browser eval '[...document.querySelectorAll(".files button")].find(b=>b.dataset.name=="src").click()' --pane "$FP" >/dev/null; sleep 1
check "...a folder opens in place" "$($CLI browser eval "$FN" --pane "$FP")" '^\.\./|in.txt$'
$CLI browser eval '[...document.querySelectorAll(".files button")].find(b=>b.dataset.name=="in.txt").click()' --pane "$FP" >/dev/null; sleep 1
check "...a file opens in a preview" "$(cat "$(ls -t "$DIR"/preview/*.html | head -1)")" "<td class=code>x</td>"
check "...a missing folder says so" "$($CLI files "$FB/nope" 2>&1)" "^error: no such folder"
check "preview of a missing file says so" "$($CLI preview "$PV/nope.md")" "error: no such file"
printf '[bad](javascript:alert%%281%%29) [ok](notes.md)\n' > "$PV/links.md"
$CLI preview "$PV/links.md" >/dev/null; sleep 0.8; LH=$(cat "$(ls -t "$DIR"/preview/*.html | head -1)")
check "a preview link can't run script" "$LH" '<a href="#">bad</a>'
check "...and a link to a file beside it stays" "$LH" '<a href="notes.md">ok</a>'
$CLI key w cmd,shift >/dev/null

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
