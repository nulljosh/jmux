# The terminal itself: workspaces, panes, keys, browser pane, previews, files.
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
WPORT=$((10000 + $$ % 9000))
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
