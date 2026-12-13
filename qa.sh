#!/bin/sh
# Headless QA: launches jmux off-screen with its own socket + config, drives it via the CLI, prints PASS/FAIL.
# Usage: ./qa.sh [shots-dir]   (screenshots land there; default: a temp dir)
cd "$(dirname "$0")"
APP=build/jmux.app/Contents/MacOS/jmux
DIR=$(mktemp -d /tmp/jmuxqa.XXXX)
SHOTS=${1:-$DIR}
mkdir -p "$SHOTS" "$DIR/cfg/ghostty"
unset JMUX_PANE_ID JMUX_WORKSPACE_ID  # when QA runs inside jmux, never aim at the real app's panes
export JMUX_LONG_RUN=2 JMUX_QA=1 JMUX_QA_DIR="$DIR" JMUX_SOCKET="$DIR/jmux.sock" XDG_CONFIG_HOME="$DIR/cfg"
# jmux ssh talks to a stand-in ssh: the "remote" is a folder here, and -R becomes a symlink to the socket.
export JMUX_SSH="$DIR/fake-ssh" JMUX_SSH_CONFIG="$DIR/ssh_config"
export JMUX_APPEARANCE=dark   # light:/dark: themes pick the dark half, whatever this Mac is set to
# The session vault reads Claude Code's sessions from here, never the real ~/.claude, and runs a stand-in claude.
export CLAUDE_CONFIG_DIR="$DIR/claude" JMUX_CLAUDE="$DIR/fake-claude"
# Flows read Keychain secrets through a stand-in security: items are files in $DIR/keychain.
export GEMINI_CLI_HOME="$DIR/gemini" JMUX_DETECT_QUIET=1.5
export JMUX_SECURITY="$DIR/security"
export JMUX_CRASH_DIR="$DIR/crashes"; mkdir -p "$DIR/crashes"   # simulator crash reports land here, not in ~/Library
printf '#!/bin/sh\necho "  153600"\n' > "$DIR/ps"; chmod +x "$DIR/ps"; export JMUX_PS="$DIR/ps"   # sim perf's memory reads: 150 MB
printf '#!/bin/sh\necho "fake-claude $*"\n' > "$DIR/fake-claude"; chmod +x "$DIR/fake-claude"
printf 'Host devbox\n  HostName 10.0.0.5\nHost *.corp\n  User me\nHost a b\n' > "$DIR/ssh_config"
cat > "$DIR/fake-ssh" <<FAKE
#!/bin/sh
while [ \$# -gt 0 ]; do case "\$1" in -o) shift 2 ;; -t) shift ;; -R) ln -sf "\${2#*:}" "\${2%%:*}"; shift 2 ;; -*) shift ;; *) break ;; esac; done
echo "\$1" >> "$DIR/ssh-hosts.log"; shift
mkdir -p "$DIR/remote"; HOME="$DIR/remote" SHELL=/bin/sh exec sh -c "\$*"
FAKE
chmod +x "$DIR/fake-ssh"
printf 'font-size = 13\n' > "$DIR/cfg/ghostty/config"
# Same colour theme as the real app, so QA windows and screenshots match it.
grep -E '^[[:space:]]*theme[[:space:]]*=' "$HOME/.config/ghostty/config" 2>/dev/null | tail -1 >> "$DIR/cfg/ghostty/config"
printf '#!/bin/sh\necho '"'"'{"number":42,"state":"OPEN","isDraft":false}'"'"'\n' > "$DIR/gh"; chmod +x "$DIR/gh"; export JMUX_GH="$DIR/gh"
# The simulator pane talks to a stand-in xcrun (fake simctl and xcodebuild), so QA never boots a real one.
export JMUX_XCRUN="$DIR/xcrun"
export JMUX_SIMHID="$DIR/simhid"
# Mac apps go through a stand-in jmux-ax, so QA never touches a real app.
export JMUX_AX="$DIR/ax"
CLI=bin/jmux
fails=0; PID=
check() { if [ "$2" = "$3" ] || printf '%s' "$2" | grep -q -- "$3"; then echo "PASS $1"; else echo "FAIL $1 (got: $2 | want: $3)"; fails=$((fails+1)); fi; }
field() { $CLI state | cut -f"$1"; }
launch() {
  "$APP" >>"$DIR/log" 2>&1 & PID=$!
  i=0; until $CLI ping 2>/dev/null | grep -q pong || [ $i -gt 60 ]; do sleep 0.1; i=$((i+1)); done
}
clean_prompt() { $CLI send "PROMPT='%F{8}%1~%f %F{blue}❯%f '; clear\\n" "$1" >/dev/null; }

launch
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
$CLI key b cmd >/dev/null; sleep 0.5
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
for i in 1 2 3 4 5 6 7 8 9 10; do curl -s "localhost:$WPORT" >/dev/null && break; sleep 0.3; done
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
cat > "$DIR/page.html" <<'HTML'
<!doctype html><title>QA Page</title>
<h1>Sign in</h1>
<label>Email <input id=email></label>
<p id=echo>echo: </p>
<button id=go onclick="document.getElementById('out').textContent='clicked '+document.getElementById('email').value; console.log('pressed', 42)">Press me</button>
<p id=out>waiting</p>
<a href="#next">Next page</a>
<script>
document.getElementById('email').addEventListener('input', e => document.getElementById('echo').textContent = 'echo: ' + e.target.value);
console.warn('page loaded'); setTimeout(() => { document.body.insertAdjacentHTML('beforeend', '<p>later text</p>') }, 700);
</script>
HTML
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
sed -i '' '/^hibernate-after/d' "$DIR/cfg/jmux/config"; $CLI wake "$RVW" >/dev/null; $CLI select rvb >/dev/null
# How long, and the last event (41.0)
$CLI agent working "$RVW" >/dev/null; $CLI notify Claude "Run make deploy?" "$RVW" >/dev/null; $CLI agent blocked "$RVW" >/dev/null; sleep 2.2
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
$CLI select "$($CLI list | grep -n feat-cp | cut -d: -f1)" >/dev/null; $CLI worktree-remove >/dev/null
rm -rf "$DIR/repo/node_modules" "$DIR/repo/.env" "$DIR/repo/loose.txt" "$DIR/cfg/jmux/config"; [ -f "$DIR/cfg.keep" ] && mv "$DIR/cfg.keep" "$DIR/cfg/jmux/config"
check "back to where we were" "$($CLI list | wc -l | tr -d ' ')" "$WN"

# From a GitHub issue to an agent (43.0)
printf '#!/bin/sh\ncase "$*" in "issue view 12 "*) echo "Crash on launch; \\$(touch %s/pwned) '"'"'x'"'"' é" ;; "issue list"*) echo "12 OPEN Crash" ;; *) echo "no such issue" >&2; exit 1 ;; esac\n' "$DIR" > "$DIR/gh-issue"; chmod +x "$DIR/gh-issue"
printf '#!/bin/sh\necho "AGENT[$1]"; sleep 60\n' > "$DIR/issue-agent"; chmod +x "$DIR/issue-agent"
HERE=$PWD
check "jmux issues lists them" "$(JMUX_GH="$DIR/gh-issue" $CLI issues)" "^12 OPEN Crash$"
IW=$(cd "$DIR/repo" && JMUX_GH="$DIR/gh-issue" "$HERE/$CLI" issue '#12' --agent "$DIR/issue-agent"); sleep 2.5
check "jmux issue opens a worktree named after it" "$($CLI list --json | python3 -c "import json,sys; print([w['branch'] for w in json.load(sys.stdin) if w['id']=='$IW'])")" "issue-12-crash-on-launch-touch"
IP=$($CLI list --json | python3 -c "import json,sys; print([w['panes'][0]['id'] for w in json.load(sys.stdin) if w['id']=='$IW'][0])")
check "...with the agent told where to read it" "$($CLI read "$IP" 200 | tr -d '\n')" "AGENT\[Work on GitHub issue #12 .*gh issue view 12 --comments"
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

# jmux on iPhone: the remote link (8.1)
PROBE=build/remote-probe
[ "$PROBE" -nt ios/Shared/RemoteClient.swift ] || swiftc -O ios/Shared/RemoteClient.swift ios/Probe/main.swift -o "$PROBE" 2>/dev/null
RPORT=$((20000 + $$ % 9000 + 11))
check "remote is off until you turn it on" "$($CLI remote)" "^off$"
mkdir -p "$DIR/cfg/jmux"; printf 'remote = true\nremote-port = %s\n' "$RPORT" > "$DIR/cfg/jmux/config"; $CLI reload >/dev/null; sleep 1
RL=$($CLI remote | cut -f2)
check "turning it on listens on the configured port" "$($CLI remote | cut -f1)" "^$RPORT$"
check "the pairing link carries the key and port" "$RL" "^jmux://pair?k=.*&p=$RPORT$"
check "the key file is yours alone" "$(stat -f %Lp "$DIR/remote.key")" "^600$"
export PROBE_HOST=127.0.0.1
check "a paired phone connects and says hello" "$($PROBE "$RL" hello)" "^jmux [0-9]"
check "...and sees the workspaces" "$($PROBE "$RL" list-json)" '"name":"tmp"'
BADL=$(printf '%s' "$RL" | sed 's/k=[^&]*/k=AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA/')
BADOUT=$($PROBE "$BADL" list-json); BADRC=$?
check "a phone with the wrong key is refused" "$BADOUT rc=$BADRC" "error: .*rc=1"
check "a phone can't quit jmux or run anything else" "$($PROBE "$RL" quit)" "^error: not allowed"
check "...or reach the tmux and browser commands" "$($PROBE "$RL" browser snapshot)" "^error: not allowed"
$CLI new /tmp phone >/dev/null; sleep 0.8; PHP=$(field 1); $CLI select 1 >/dev/null
$CLI agent blocked "$PHP" >/dev/null
check "the phone sees who's waiting" "$($PROBE "$RL" waiting)" "$PHP	phone"
check "...and can allow it" "$($PROBE "$RL" decide allow "$PHP")" "^ok$"
check "...which puts it back to work" "$($CLI agent "" "$PHP")" "^working$"
$CLI send '\003' "$PHP" >/dev/null; sleep 0.4
check "the phone can type into a pane" "$($PROBE "$RL" send 'echo from-the-phone\r' "$PHP" >/dev/null; sleep 0.8; $CLI read "$PHP" --lines 6)" "^from-the-phone"
check "...and read it back" "$($PROBE "$RL" read "$PHP" 6)" "from-the-phone"
OLDL=$RL; $CLI remote new-key >/dev/null
i=0; until [ "$($CLI remote)" != off ] || [ $i -gt 50 ]; do sleep 0.1; i=$((i+1)); done; RL=$($CLI remote | cut -f2)
check "a new code unpairs the old phone" "$($PROBE "$OLDL" ping; echo "rc=$?")" "rc=1"
check "...and the new code works" "$($PROBE "$RL" ping)" "^pong$"
check "...and no shell holds the phone's port (sockets are close-on-exec)" "[$(lsof -nP -a -c zsh -c bash -iTCP:$RPORT 2>/dev/null)]" "^\[\]$"
printf '' > "$DIR/cfg/jmux/config"; $CLI reload >/dev/null; sleep 0.5
check "turning it off stops listening" "$($CLI remote)" "^off$"
check "...and phones can't connect" "$($PROBE "$RL" ping; echo "rc=$?")" "rc=1"
unset PROBE_HOST
$CLI select "$($CLI list | grep -n ' phone ' | cut -d: -f1)" >/dev/null; $CLI key w cmd,shift >/dev/null

# Events, automations and project commands (8.2)
mkdir -p "$DIR/ev/app/src" "$DIR/cfg/jmux"
printf '{"commands": [{"name": "Hello", "command": "echo hi-from-$((40+2))"}, {"name": "Tests", "command": "echo t"}]}' > "$DIR/ev/app/jmux.json"
printf 'on-blocked = echo "$JMUX_EVENT|$JMUX_WORKSPACE|$JMUX_DETAIL" >> %s/auto.log\n' "$DIR" > "$DIR/cfg/jmux/config"; $CLI reload >/dev/null
EVH=$($CLI events head)
check "events head is a sequence number" "$EVH" "^[0-9][0-9]*$"
$CLI events --since "$EVH" > "$DIR/follow.txt" 2>/dev/null & EVF=$!
$CLI new "$DIR/ev/app/src" evws >/dev/null; sleep 1
EVP=$($CLI list --json | python3 -c "import json,sys; print([p['id'] for w in json.load(sys.stdin) if w['name']=='evws' for p in w['panes']][0])")
JMUX_PANE_ID=$EVP $CLI agent working >/dev/null; JMUX_PANE_ID=$EVP $CLI notify Claude "needs permission" >/dev/null; JMUX_PANE_ID=$EVP $CLI agent blocked >/dev/null
i=0; until grep -q blocked "$DIR/follow.txt" 2>/dev/null || [ $i -gt 30 ]; do sleep 0.2; i=$((i+1)); done
EVS=$($CLI events --once --since "$EVH" | cut -f2,3 | tr '\t\n' ': ')
check "events log new workspaces, agent states and notifications in order" "$EVS" "workspace-new:evws working:evws notify:evws blocked:evws"
check "jmux events follows them live" "$(cut -f2 "$DIR/follow.txt" | tr '\n' ' ')" "workspace-new working notify blocked"
kill $EVF 2>/dev/null; pkill -f "nc -U $DIR/jmux.sock" 2>/dev/null
i=0; until [ -s "$DIR/auto.log" ] || [ $i -gt 25 ]; do sleep 0.2; i=$((i+1)); done
check "on-blocked runs with the event in its environment" "$(cat "$DIR/auto.log" 2>/dev/null)" "^blocked|evws|needs permission$"
check "jmux lists the project's jmux.json commands from a subfolder" "$($CLI run | cut -f1 | tr '\n' ' ')" "^Hello Tests $"
check "...and runs one by prefix in a new pane" "$($CLI run hel)" "^ok$"
i=0; until $CLI read 2>/dev/null | grep -q "hi-from-42" || [ $i -gt 30 ]; do sleep 0.2; i=$((i+1)); done
check "...named after it, in the project folder" "$($CLI list --json | python3 -c "import json,sys; print([(p.get('name'),p['cwd']) for w in json.load(sys.stdin) if w['name']=='evws' for p in w['panes']])")" "'Hello', '[^']*/ev/app'"
check "...that runs the command" "$($CLI read)" "hi-from-42"
check "jmux survives a follower that hung up (no SIGPIPE)" "$($CLI ping)" "^pong$"
check "an unknown command says so" "$($CLI run nope)" "^error: no command nope"
printf '' > "$DIR/cfg/jmux/config"; $CLI reload >/dev/null
$CLI select "$($CLI list | grep -n ' evws' | cut -d: -f1)" >/dev/null; $CLI key w cmd,shift >/dev/null

# Broadcast input; swap, break and join panes; a workspace in its own window (8.3)
bcj() { $CLI list --json | python3 -c "import json,sys; ws=json.load(sys.stdin); $1"; }
$CLI new "$DIR" bc >/dev/null; sleep 0.8; $CLI split right >/dev/null; sleep 0.8
P1=$(bcj "print([w['panes'] for w in ws if w['name']=='bc'][0][0]['id'])"); P2=$(bcj "print([w['panes'] for w in ws if w['name']=='bc'][0][1]['id'])")
check "broadcast turns on" "$($CLI broadcast on)" "^on$"
check "...and shows in list --json" "$(bcj "print([w.get('broadcast') for w in ws if w['name']=='bc'][0])")" "^True$"
$CLI type 'echo bc-$((6*7))\r' >/dev/null
i=0; until $CLI read "$P1" | grep -q "bc-42" || [ $i -gt 30 ]; do sleep 0.2; i=$((i+1)); done
check "typing in one pane types in every pane" "$($CLI read "$P1")" "bc-42"
check "...including the one you're in" "$($CLI read "$P2")" "bc-42"
$CLI snapshot "$SHOTS/broadcast.png" >/dev/null
$CLI send 'echo sent-$((5*5))\n' "$P2" >/dev/null; sleep 1
check "text jmux sends for you stays in its pane" "$($CLI read "$P1" | grep -c 'sent-25')/$($CLI read "$P2" | grep -c 'sent-25')" "^0/[12]$"
$CLI broadcast off >/dev/null; $CLI type 'echo solo-$((3*3))\r' >/dev/null; sleep 1
check "with broadcast off, typing stays put" "$($CLI read "$P1" | grep -c 'solo-9')/$($CLI read "$P2" | grep -c 'solo-9')" "^0/[12]$"
$CLI swap >/dev/null; sleep 0.3
check "swap trades places with the next pane" "$(bcj "print(' '.join(p['id'] for p in [w['panes'] for w in ws if w['name']=='bc'][0]))")" "^$P2 $P1$"
NWS=$($CLI list | wc -l | tr -d ' ')
check "break moves the pane into a workspace of its own" "$($CLI break)" "^ok$"
sleep 0.5
check "...one more workspace" "$($CLI list | wc -l | tr -d ' ')" "^$((NWS+1))$"
check "...the old one keeps the other pane" "$(bcj "print(len([w['panes'] for w in ws if w['name']=='bc'][0]))")" "^1$"
$CLI type 'echo still-$((2*4))\r' >/dev/null
i=0; until $CLI read "$P2" | grep -q "still-8" || [ $i -gt 30 ]; do sleep 0.2; i=$((i+1)); done
check "...and its shell carries on" "$($CLI read "$P2")" "still-8"
check "join moves it back" "$($CLI join bc)" "^ok$"
sleep 0.5
check "...the emptied workspace goes away" "$($CLI list | wc -l | tr -d ' ')" "^$NWS$"
check "...and bc has both panes again" "$(bcj "print(sorted(p['id'] for p in [w['panes'] for w in ws if w['name']=='bc'][0]) == sorted(['$P1','$P2']))")" "^True$"
check "a workspace gets its own window" "$($CLI window)" "^ok$"
sleep 0.5
check "...marked in list --json" "$(bcj "print([w.get('window') for w in ws if w['name']=='bc'][0])")" "^True$"
$CLI type 'echo win-$((7*7))\r' >/dev/null
i=0; until $CLI read "$P2" | grep -q "win-49" || [ $i -gt 30 ]; do sleep 0.2; i=$((i+1)); done
check "...where its panes still work" "$($CLI read "$P2")" "win-49"
$CLI select 1 >/dev/null; sleep 0.3
check "picking another workspace selects it" "$(bcj "print([w['name'] for w in ws if w['selected']][0] != 'bc')")" "^True$"
$CLI select "$($CLI list | grep -n ' bc ' | cut -d: -f1)" >/dev/null; sleep 0.3
check "picking it in the sidebar selects it again" "$(bcj "print([w['name'] for w in ws if w['selected']][0])")" "^bc$"
check "window main puts it back" "$($CLI window main)" "^ok$"
sleep 0.5
check "...no longer in a window of its own" "$(bcj "print([w.get('window') for w in ws if w['name']=='bc'][0])")" "^None$"
$CLI type 'echo back-$((8*8))\r' >/dev/null
i=0; until $CLI read "$P2" | grep -q "back-64" || [ $i -gt 30 ]; do sleep 0.2; i=$((i+1)); done
check "...and its panes still work in the main window" "$($CLI read "$P2")" "back-64"
$CLI key w cmd,shift >/dev/null; sleep 0.3

# Remote machines: jmux ssh relays agent hooks; saved hosts (9.0)
check "hosts lists your ssh config, without wildcards" "$($CLI hosts | tr '\n' ' ')" "devbox a b $"
SSHW=$($CLI ssh qa-box)
check "jmux ssh opens a workspace named after the host" "$($CLI list | grep -c ' qa-box ')" "^1$"
SSHP=$($CLI list --json | python3 -c "import json,sys; print([w['panes'][0]['id'] for w in json.load(sys.stdin) if w['name']=='qa-box'][0])")
i=0; until [ -x "$DIR/remote/.local/bin/jmux" ] || [ $i -gt 40 ]; do sleep 0.25; i=$((i+1)); done
check "...copies the jmux CLI to the host" "$(sed -n 2p "$DIR/remote/.local/bin/jmux")" "^# jmux CLI"
i=0; until $CLI read "$SSHP" | grep -q "hooks setup" || [ $i -gt 30 ]; do sleep 0.25; i=$((i+1)); done
check "...and says how to wire up its agents" "$($CLI read "$SSHP")" 'run "jmux hooks setup" here once'
sleep 1; $CLI send 'jmux agent working\n' "$SSHP" >/dev/null
i=0; until [ "$($CLI agent "" "$SSHP")" = working ] || [ $i -gt 30 ]; do sleep 0.2; i=$((i+1)); done
check "an agent on the host sets this pane's state" "$($CLI agent "" "$SSHP")" "^working$"
$CLI send 'jmux notify Remote "hello from qa-box"\n' "$SSHP" >/dev/null
i=0; until $CLI notes | grep -q "hello from qa-box" || [ $i -gt 30 ]; do sleep 0.2; i=$((i+1)); done
check "...and its notifications ring here" "$($CLI notes)" "hello from qa-box"
check "the host joins the saved list, most recent first" "$($CLI hosts | head -1)" "^qa-box$"
check "a host can't smuggle in options" "$($CLI ssh -oProxyCommand=x)" "^error: not a host"
rm -f "/tmp/jmux-$(printf '%s' "$SSHP" | cut -c1-8 | tr 'A-Z' 'a-z').sock"
$CLI select "$($CLI list | grep -n ' qa-box ' | cut -d: -f1)" >/dev/null; $CLI key w cmd,shift >/dev/null; sleep 0.3

# Theme gallery, light and dark, the quick terminal (9.1)
check "a dark theme by default (jmux's, or your Ghostty one)" "$($CLI theme)" "	dark$"
check "a light theme gives a light window" "$($CLI theme "Catppuccin Latte")" "^Catppuccin Latte	light$"
sleep 0.5; $CLI snapshot "$SHOTS/theme-light.png" >/dev/null
check "theme = light:A,dark:B follows the Mac" "$($CLI theme auto "Tokyo Night Day" "Tokyo Night")" "^Tokyo Night	dark$"
check "...and is written to the config" "$(grep '^theme' "$DIR/cfg/jmux/config")" "light:Tokyo Night Day,dark:Tokyo Night"
check "an unknown theme says so" "$($CLI theme "No Such Theme")" "^error: no theme"
$CLI snapshot "$SHOTS/settings-themes.png" settings >/dev/null; sleep 0.8; $CLI snapshot "$SHOTS/settings-themes.png" settings >/dev/null
check "the settings gallery renders" "$(test -s "$SHOTS/settings-themes.png" && echo yes)" "^yes$"
check "back to the default" "$($CLI theme default)" "	dark$"
check "no quick terminal until asked" "$($CLI quick status)" "^none$"
NWQ=$($CLI list | wc -l | tr -d ' ')
check "jmux quick shows it" "$($CLI quick)" "^shown$"
sleep 0.8
check "...as a workspace in its own panel" "$($CLI list --json | python3 -c "import json,sys; print([(w['name'], w.get('window')) for w in json.load(sys.stdin) if w['name']=='Quick'])")" "('Quick', True)"
$CLI type 'echo quick-$((9*9))\r' >/dev/null
QP=$($CLI list --json | python3 -c "import json,sys; print([w['panes'][0]['id'] for w in json.load(sys.stdin) if w['name']=='Quick'][0])")
i=0; until $CLI read "$QP" | grep -q "quick-81" || [ $i -gt 30 ]; do sleep 0.2; i=$((i+1)); done
check "...with a working shell" "$($CLI read "$QP")" "quick-81"
$CLI snapshot "$SHOTS/quick.png" quick >/dev/null
check "jmux quick again hides it" "$($CLI quick)" "^hidden$"
check "...and selects a main-window workspace" "$($CLI list --json | python3 -c "import json,sys; print([w['name'] for w in json.load(sys.stdin) if w['selected']][0] != 'Quick')")" "^True$"
check "...and brings back the same one" "$($CLI quick)/$($CLI list | wc -l | tr -d ' ')" "^shown/$((NWQ+1))$"
printf 'quick-terminal = ctrl+opt+grave\n' > "$DIR/cfg/jmux/config"; $CLI reload >/dev/null; sleep 0.3
check "quick-terminal = <key> registers a global hotkey" "$($CLI quick hotkey)" "^ctrl+opt+grave$"
printf '' > "$DIR/cfg/jmux/config"; $CLI reload >/dev/null; sleep 0.3
check "...and goes away when removed" "$($CLI quick hotkey)" "^off$"
$CLI select "$($CLI list | grep -n ' Quick ' | cut -d: -f1)" >/dev/null; $CLI key w cmd,shift >/dev/null; sleep 0.3
check "closing it removes the quick terminal" "$($CLI quick status)" "^none$"

# Keep the Mac awake while agents work; record a pane as an asciicast (9.2)
$CLI new "$DIR" rec >/dev/null; sleep 0.8
RP=$($CLI list --json | python3 -c "import json,sys; print([w['panes'][0]['id'] for w in json.load(sys.stdin) if w['name']=='rec'][0])")
AW0=$($CLI awake | cut -f2 | cut -d' ' -f1); AW0=${AW0:-0}; [ "$($CLI awake)" = off ] && AW0=0
$CLI agent working "$RP" >/dev/null
check "a working agent keeps the Mac awake" "$($CLI awake)" "^on	$((AW0+1)) working$"
check "...with a power assertion macOS can see" "$(pmset -g assertions | grep -c 'jmux: agents are working')" "^[1-9]"
$CLI agent idle "$RP" >/dev/null
if [ "$AW0" = 0 ]; then check "...and lets it sleep once none are" "$($CLI awake)" "^off$"; else check "...and counts down as they stop" "$($CLI awake)" "	$AW0 working$"; fi
check "record start writes where you say" "$($CLI record start "$DIR/rec.cast")" "rec.cast$"
check "record status shows it" "$($CLI record status)" "^recording	"
$CLI type 'echo rec-$((6*7)) héllo\r' >/dev/null
i=0; until $CLI read "$RP" | grep -q "^rec-42" || [ $i -gt 30 ]; do sleep 0.2; i=$((i+1)); done
sleep 0.5
check "record stop gives back the file" "$($CLI record stop)" "rec.cast$"
check "...an asciicast v2 with the output, accents intact" "$(python3 -c "
import json,sys
lines=open('$DIR/rec.cast',encoding='utf-8').read().splitlines()
h=json.loads(lines[0]); ev=[json.loads(l) for l in lines[1:]]
out=''.join(e[2] for e in ev if e[1]=='o')
ok=h['version']==2 and h['width']>0 and all(isinstance(e[0],float) or isinstance(e[0],int) for e in ev) and 'rec-42 héllo' in out
print('ok' if ok else 'bad %r %r' % (h, out[-200:]))")" "^ok$"
check "...and stops recording" "$($CLI record status)" "^off$"
$CLI key w cmd,shift >/dev/null; sleep 0.3

# 10.0: GPU renderer, covered windows stop drawing, kitty keyboard and graphics protocols
cat > "$DIR/kitty.py" <<'PYK'
import os, sys, time, select, termios, tty, base64, zlib, struct
out, mode = sys.argv[1], sys.argv[2]
fd = 0; old = termios.tcgetattr(fd); tty.setraw(fd)
def png(w, h, rgb):
    raw = b''.join(b'\x00' + bytes(rgb) * w for _ in range(h))
    def chunk(t, d): return struct.pack('>I', len(d)) + t + d + struct.pack('>I', zlib.crc32(t + d) & 0xffffffff)
    return b'\x89PNG\r\n\x1a\n' + chunk(b'IHDR', struct.pack('>IIBBBBB', w, h, 8, 2, 0, 0, 0)) + chunk(b'IDAT', zlib.compress(raw)) + chunk(b'IEND', b'')
try:
    if mode == 'keys':
        os.write(1, b'\x1b[>1u\x1b[?u')          # push "disambiguate" and ask what's set
    else:
        os.write(1, b'\x1b_Gi=31,s=1,v=1,a=q,t=d,f=24;AAAA\x1b\\')   # does the terminal speak kitty graphics?
        os.write(1, b'\x1b_Gf=100,a=T,c=12,r=4;' + base64.b64encode(png(96, 32, (10, 132, 255))) + b'\x1b\\\r\n')
    buf = b''; end = time.time() + 4
    while time.time() < end:
        r, _, _ = select.select([0], [], [], 0.2)
        if r: buf += os.read(0, 256)
    open(out, 'w').write(repr(buf))
finally:
    if mode == 'keys': os.write(1, b'\x1b[<u')
    termios.tcsetattr(fd, termios.TCSADRAIN, old)
PYK
mkdir -p "$DIR/cfg/jmux"; $CLI new "$DIR" ten >/dev/null; sleep 1
check "CoreText draws by default" "$($CLI renderer)" "^coretext$"
printf 'renderer = metal\n' > "$DIR/cfg/jmux/config"; $CLI reload >/dev/null; sleep 1
check "renderer = metal draws on the GPU" "$($CLI renderer)" "^metal$"
$CLI type 'echo metal-$((3*11))\r' >/dev/null; sleep 1.5
$CLI snapshot "$SHOTS/metal.png" >/dev/null
check "...and the shell still works under it" "$($CLI screen)" "metal-33"
printf '' > "$DIR/cfg/jmux/config"; $CLI reload >/dev/null; sleep 0.5
check "...and switches back without a relaunch" "$($CLI renderer)" "^coretext$"
check "a covered window stops drawing" "$($CLI drawing covered)" "^off$"
check "...and draws again when it shows" "$($CLI drawing shown)" "^on$"
$CLI type "python3 $DIR/kitty.py $DIR/keys.out keys\r" >/dev/null; sleep 1.2
$CLI press return shift >/dev/null; sleep 0.3; $CLI press escape >/dev/null
i=0; until [ -s "$DIR/keys.out" ] || [ $i -gt 40 ]; do sleep 0.2; i=$((i+1)); done
check "kitty keyboard: an app can turn it on and ask" "$(cat "$DIR/keys.out" 2>/dev/null)" '\\x1b\[?1u'
check "...Shift+Return arrives as its own key (CSI 13;2u)" "$(cat "$DIR/keys.out" 2>/dev/null)" '\\x1b\[13;2u'
check "...and Escape is no longer a bare ESC (CSI 27u)" "$(cat "$DIR/keys.out" 2>/dev/null)" '\\x1b\[27u'
$CLI type "clear; python3 $DIR/kitty.py $DIR/gfx.out gfx\r" >/dev/null
i=0; until [ -s "$DIR/gfx.out" ] || [ $i -gt 40 ]; do sleep 0.2; i=$((i+1)); done
check "kitty graphics: the query is answered OK" "$(cat "$DIR/gfx.out" 2>/dev/null)" 'Gi=31;OK'
$CLI snapshot "$SHOTS/kitty-image.png" >/dev/null
$CLI key w cmd,shift >/dev/null; sleep 0.3

# 11.0: the Claude plan meter: the status line reports it, the sidebar shows it, rises split by workspace, prompts held near the limit
$CLI usage hold default >/dev/null
$CLI new "$DIR" plan-a >/dev/null; sleep 0.6
$CLI new "$DIR" plan-b >/dev/null; sleep 0.6
paneof() { $CLI list --json | python3 -c "import json,sys; print([w['panes'][0]['id'] for w in json.load(sys.stdin) if w['name']=='$1'][0])"; }
wsof() { $CLI list --json | python3 -c "import json,sys; print([w['id'] for w in json.load(sys.stdin) if w['name']=='$1'][0])"; }
PA=$(paneof plan-a); PB=$(paneof plan-b)
NOW=$(date +%s); R5=$((NOW+7200)); R7=$((NOW+400000))
sl() { printf '{"session_id":"%s","model":{"id":"claude-opus-5-5","display_name":"Opus 5.5"},"cost":{"total_cost_usd":%s,"total_duration_ms":500},"rate_limits":{"five_hour":{"used_percentage":%s,"resets_at":%s},"seven_day":{"used_percentage":20,"resets_at":%s}}}' "$1" "$2" "$3" "${4:-$R5}" "$R7"; }
EH=$($CLI events head)
check "statusline prints a short line" "$(sl s-a 1.0 40 | JMUX_PANE_ID=$PA $CLI statusline)" "^Opus 5.5 · 5h 40% · 7d 20%$"
sleep 0.5
check "...and feeds the plan meter" "$($CLI usage | head -2 | tr '\t\n' '  ')" "^5h 40 $R5 7d 20 $R7"
check "...or runs your own status line on the same input" "$(sl s-a 1.0 40 | JMUX_PANE_ID=$PA $CLI statusline -- head -c 14)" '^{"session_id"'
check "...and still prints one with the app gone" "$(sl s-a 1.0 40 | JMUX_SOCKET=$DIR/none.sock $CLI statusline)" "^Opus 5.5 · 5h 40%"
sl s-b 3.0 40 | JMUX_PANE_ID=$PB $CLI statusline >/dev/null; sleep 0.5
sl s-a 2.0 44 | JMUX_PANE_ID=$PA $CLI statusline >/dev/null; sleep 0.5
check "a rise is split by what each workspace spent" "$($CLI usage workspaces | tr '\t\n' '  ')" "^plan-b 3.0 plan-a 1.0 $"
check "...and shows in list --json" "$($CLI list --json | python3 -c "import json,sys; print([w.get('plan') for w in json.load(sys.stdin) if w['name']=='plan-b'][0])")" "^3\(\.0\)\{0,1\}$"
sl s-a 2.5 96 | JMUX_PANE_ID=$PA $CLI statusline >/dev/null; sleep 0.5
check "crossing the line is an event (on-limit)" "$($CLI events --once --since $EH | grep -c '	limit	')" "^1$"
$CLI agent idle "$PA" >/dev/null
HOOK1='{"hook_event_name":"UserPromptSubmit","session_id":"s-a","prompt":"fix the \"flaky\" test\nand push"}'
check "near the limit a new prompt is held" "$(printf '%s' "$HOOK1" | JMUX_PANE_ID=$PA $CLI claude-hook)" '"decision":"block".*96% of its 5-hour limit'
check "...the pane keeps it, quotes and all" "$($CLI list --json | python3 -c "import json,sys; print(repr([w['panes'][0].get('held') for w in json.load(sys.stdin) if w['name']=='plan-a'][0]))")" "^'fix the \"flaky\" test\\\\nand push'$"
check "...the agent isn't marked working" "$($CLI agent "" "$PA")" "^idle$"
check "...and jmux usage counts it" "$($CLI usage | grep '^held')" "^held	1$"
$CLI select "$(wsof plan-b)" >/dev/null; sleep 0.6
$CLI snapshot "$SHOTS/plan-meter.png" >/dev/null
check "sending the same prompt again lets it through" "$(printf '%s' "$HOOK1" | JMUX_PANE_ID=$PA $CLI claude-hook)" ""
check "...and clears the hold" "$($CLI usage | grep '^held')" "^held	0$"
$CLI agent idle "$PA" >/dev/null
check "another prompt is held" "$(printf '%s' '{"hook_event_name":"UserPromptSubmit","prompt":"echo released-$((6*7))"}' | JMUX_PANE_ID=$PA $CLI claude-hook)" '"decision":"block"'
sl s-a 2.6 3 $((NOW+25200)) | JMUX_PANE_ID=$PB $CLI statusline >/dev/null
i=0; until $CLI read "$PA" | grep -q "^released-42" || [ $i -gt 30 ]; do sleep 0.2; i=$((i+1)); done
check "after the reset jmux sends it by itself" "$($CLI read "$PA")" "^released-42"
check "...with reset and released events" "$($CLI events --once --since $EH | cut -f2 | grep -E '^(reset|released)$' | sort -u | tr '\n' ' ')" "^released reset $"
check "...and a new window clears the split" "$($CLI usage workspaces)" ""
$CLI usage hold off >/dev/null
sl s-a 2.7 99 | JMUX_PANE_ID=$PA $CLI statusline >/dev/null; sleep 0.5
check "usage hold off never holds" "$(printf '%s' '{"hook_event_name":"UserPromptSubmit","prompt":"go"}' | JMUX_PANE_ID=$PA $CLI claude-hook)" ""
check "usage hold sets the line" "$($CLI usage hold 90)" "^hold	90$"
$CLI usage hold default >/dev/null
HC2="$DIR/claude2.json"
printf '{"statusLine":{"type":"command","command":"my-line --short","padding":0}}' > "$HC2"
$CLI hooks setup --claude "$HC2" --codex "$DIR/codex2.toml" >/dev/null
check "hooks setup puts jmux statusline in front of yours" "$(python3 -c "import json; print(json.load(open('$HC2'))['statusLine']['command'])")" "jmux statusline -- my-line --short$"
check "...and says so" "$($CLI hooks --claude "$HC2" --codex "$DIR/codex2.toml" | grep '^statusline' | cut -f2)" "^installed$"
$CLI hooks remove --claude "$HC2" >/dev/null
check "remove gives you your own status line back" "$(python3 -c "import json; d=json.load(open('$HC2'))['statusLine']; print(d['command'], d['padding'])")" "^my-line --short 0$"
mkdir -p "$DIR/cfg/jmux"
printf '{"five_hour":{"used_percentage":61,"resets_at":%s},"seven_day":{"used_percentage":30,"resets_at":%s}}' $((NOW+9000)) "$R7" > "$DIR/usage.json"
printf 'usage-file = %s\n' "$DIR/usage.json" > "$DIR/cfg/jmux/config"; $CLI reload >/dev/null; sleep 0.5
check "usage-file feeds the meter too" "$($CLI usage tick | head -1 | cut -f1-2)" "^5h	61$"
printf '' > "$DIR/cfg/jmux/config"; $CLI reload >/dev/null
for w in plan-a plan-b; do $CLI select "$(wsof $w)" >/dev/null; $CLI key w cmd,shift >/dev/null; sleep 0.3; done

# 12.0: the session vault: every Claude Code session, searchable; resume, fork, or fork from any prompt
VS=11111111-2222-4333-8444-555555555555; VS2=aaaaaaaa-bbbb-4ccc-8ddd-eeeeeeeeeeee
VP="$DIR/vproj"; mkdir -p "$VP" "$DIR/claude/projects/-tmp-vproj" "$DIR/claude/projects/-tmp-old"
VF="$DIR/claude/projects/-tmp-vproj/$VS.jsonl"
u() { printf '{"parentUuid":null,"isSidechain":%s,"type":"user","message":{"role":"user","content":%s},"uuid":"%s","timestamp":"%s","cwd":"%s","gitBranch":"main","sessionId":"%s","session_id":"%s"%s}\n' "$1" "$2" "$3" "$4" "$VP" "$VS" "$VS" "${5:-}"; }
as() { printf '{"type":"assistant","message":{"content":[{"type":"%s","%s":%s}]},"uuid":"%s","timestamp":"%s","isSidechain":false,"sessionId":"%s"}\n' "$1" "$1" "$2" "$3" "$4" "$VS"; }
{
  printf '{"type":"mode","mode":"normal","sessionId":"%s"}\n' "$VS"
  u false '"Fix the flaky login test"' u1 2026-12-01T10:00:00.000Z
  as thinking '"hmm"' a0 2026-12-01T10:00:05.000Z
  as text '"The retry token expires mid-request; I will refresh it first."' a1 2026-12-01T10:00:09.000Z
  u false '[{"type":"tool_result","tool_use_id":"t1","content":"ok"}]' r1 2026-12-01T10:00:10.000Z
  u true '"SIDECHAIN subagent prompt"' sc1 2026-12-01T10:00:11.000Z
  u false '"META reminder"' m1 2026-12-01T10:00:12.000Z ',"isMeta":true'
  u false '"<command-name>/review</command-name>\n<command-message>review</command-message>\n<command-args>the auth diff</command-args>"' u2 2026-12-01T10:05:00.000Z
  as text '"Two issues in the diff."' a2 2026-12-01T10:05:30.000Z
  u false '"Now push it"' u3 2026-12-01T10:10:00.000Z
  printf '{"type":"ai-title","aiTitle":"Flaky login test","sessionId":"%s"}\n' "$VS"
} > "$VF"
printf '{"parentUuid":null,"isSidechain":false,"type":"user","message":{"role":"user","content":"Draft the release notes for café menus"},"uuid":"o1","timestamp":"2026-11-01T09:00:00.000Z","cwd":"/nonexistent/old","sessionId":"%s"}\n' "$VS2" > "$DIR/claude/projects/-tmp-old/$VS2.jsonl"
check "vault lists every session, newest first" "$($CLI vault | cut -f1,3,5 | tr '\t\n' '| ')" "^$VS|3|Flaky login test $VS2|1|Draft the release notes for café menus $"
check "...only what you typed: no tool results, subagents or meta lines; slash commands read as typed" "$($CLI vault show $VS | cut -f1,3 | tr '\t\n' ': ')" "^1:Fix the flaky login test 2:/review the auth diff 3:Now push it $"
check "search finds words in Claude's replies too" "$($CLI vault search token expires | cut -f1,6 | tr '\t' '|')" "^$VS|Fix the flaky login test$"
check "...and accents" "$($CLI vault search CAFÉ | cut -f1)" "^$VS2$"
check "...and nothing when nothing matches" "$($CLI vault search zebra-quartz)" ""
u false '"Write the changelog"' u4 2026-12-01T11:00:00.000Z >> "$VF"
check "a session that grows is read from where it left off" "$($CLI vault show $VS | tail -1 | cut -f1,3)" "^4	Write the changelog$"
check "...with the index kept in jmux's own folder" "$(test -s "$DIR/vault-index.json" && echo yes)" "^yes$"
check "an 8-character id is enough" "$($CLI vault show ${VS%%-*} | wc -l | tr -d ' ')" "^4$"
VO=$($CLI vault open $VS); sleep 1.2
check "open resumes it in a new workspace, in its folder" "$($CLI read "$VO")" "fake-claude --resume $VS$"
check "...named after the session" "$($CLI list | grep -c 'Flaky login test')" "^1$"
VO=$($CLI vault open $VS fork); sleep 1.2
check "fork resumes it as a new session" "$($CLI read "$VO")" "fake-claude --resume $VS --fork-session"
NEW=$($CLI vault fork $VS 3)
NF="$DIR/claude/projects/-tmp-vproj/$NEW.jsonl"
check "fork from prompt 3 writes a new session" "$(test -s "$NF" && echo yes)" "^yes$"
check "...holding prompts 1 and 2 but not 3" "$(grep -c '"uuid":"u[123]"' "$NF")|$(grep -c '"uuid":"u3"' "$NF")" "^2|0$"
check "...under its own id, the original untouched" "$(grep -c "$VS" "$NF")|$(grep -c "$NEW" "$NF")|$(grep -c '"uuid":"u3"' "$VF")" "^0|[1-9][0-9]*|1$"
check "...and the vault shows it with two prompts" "$($CLI vault show $NEW | wc -l | tr -d ' ')" "^2$"
check "...named as a fork, here and in Claude Code's /resume" "$($CLI vault | grep "^$NEW" | cut -f5)" "^Flaky login test (fork at 3)$"
VO=$($CLI vault open $VS 2)
i=0; until [ "$($CLI read "$VO" | grep -o 'fake-claude --resume [0-9a-f-]*' | tail -1 | wc -c | tr -d ' ')" = 58 ] || [ $i -gt 40 ]; do sleep 0.25; i=$((i+1)); done
check "open from prompt 2 resumes a fork holding prompt 1" "$($CLI read "$VO" | grep -o 'fake-claude --resume [0-9a-f-]*' | tail -1 | wc -c | tr -d ' ')" "^58$"
check "...and a prompt number past the end says so" "$($CLI vault open $VS 9)" "^error: prompt 9 of 4"
check "Session Vault is in the palette" "$($CLI palette 'session vault')" "^Session Vault"
$CLI vault ui login >/dev/null; sleep 1.5
$CLI snapshot "$SHOTS/vault.png" vault >/dev/null; sleep 0.3; $CLI snapshot "$SHOTS/vault.png" vault >/dev/null
check "the vault window draws" "$(test -s "$SHOTS/vault.png" && echo yes)" "^yes$"
for w in $($CLI list --json | python3 -c "import json,sys; [print(w['id']) for w in json.load(sys.stdin) if w['name']=='Flaky login test']"); do $CLI select "$w" >/dev/null; $CLI key w cmd,shift >/dev/null; sleep 0.3; done

# 13.0: tasks: a checklist becomes agents in worktrees; merge ticks the line, conflicts back out, discard cleans up
TR="$DIR/trepo"; mkdir -p "$TR"
git -C "$TR" init -q -b main; git -C "$TR" config user.email qa@example.com; git -C "$TR" config user.name QA
printf '# Sprint\n- [ ] add alpha\n- [x] already done\n- [ ] add beta shared\n- [ ] add gamma shared quiet\n- [ ] add delta\n' > "$TR/TODO.md"
echo base > "$TR/shared.txt"; git -C "$TR" add -A; git -C "$TR" commit -qm base
cat > "$DIR/fake-agent" <<'AGENT'
#!/bin/sh
# Stand-in agent: says it's working (unless "quiet": no hooks), writes a file per task, commits, goes idle.
t="$1"; case "$t" in *quiet*) q=1 ;; *) q=0; jmux agent working ;; esac
sleep 0.6
echo "$t" > "$(printf '%s' "$t" | tr ' ' '-').txt"
case "$t" in *shared*) echo "$t" > shared.txt ;; esac
git add -A; git commit -qm "$t"
[ $q = 1 ] || jmux agent idle
AGENT
sed -i '' "s|jmux agent|$PWD/bin/jmux agent|g" "$DIR/fake-agent"; chmod +x "$DIR/fake-agent"
EH=$($CLI events head)
check "tasks start runs the open lines, two at a time" "$($CLI tasks start "$TR/TODO.md" --agent "$DIR/fake-agent" --max 2 | cut -f1,2,6 | tr '\t\n' ': ')" "^1:running:add alpha 2:running:add beta shared 3:queued:add gamma shared quiet 4:queued:add delta $"
check "...each in its own worktree workspace, grouped under the checklist" "$($CLI list --json | python3 -c "import json,sys; print(sum(1 for w in json.load(sys.stdin) if w.get('group')=='TODO.md' and 'trepo-worktrees/task-' in w['cwd']))")" "^2$"
i=0; until [ "$($CLI tasks | cut -f2 | sort -u | tr '\n' ' ')" = "done " ] || [ $i -gt 120 ]; do sleep 0.25; i=$((i+1)); done
check "the queue drains as tasks finish, hooks or not" "$($CLI tasks | cut -f2 | tr '\n' ' ')" "^done done done done $"
check "...a done task says what it changed" "$($CLI list --json | python3 -c "import json,sys; print([w.get('task') for w in json.load(sys.stdin) if w['name']=='add alpha'][0])")" "^Done · +0 −0 · 1 new\|^Done · +1 −0.*ready to merge$"
$CLI select "$($CLI list --json | python3 -c "import json,sys; print([w['id'] for w in json.load(sys.stdin) if w['name']=='add delta'][0])")" >/dev/null; sleep 0.8
$CLI snapshot "$SHOTS/tasks.png" >/dev/null
check "done tasks can be merged from the palette" "$($CLI palette 'merge task' | head -1)" "^Merge Task: add alpha"
WT1=$($CLI tasks | sed -n 1p | cut -f4)
check "merge brings a task into the base" "$($CLI tasks merge 1 | cut -f1)" "^merged$"
check "...as a merge commit, with its line ticked in the same commit" "$(git -C "$TR" log -1 --format=%s)|$(grep -c '^- \[x\] add alpha' "$TR/TODO.md")|$(git -C "$TR" status --porcelain | wc -l | tr -d ' ')" "^Merge task: add alpha|1|0$"
check "...and removes its worktree, branch and workspace" "$(git -C "$TR" worktree list | grep -c "$(printf '%s' "$WT1" | tr '/' '-')")|$(git -C "$TR" branch --list "$WT1" | wc -l | tr -d ' ')|$($CLI list | grep -c 'add alpha')" "^0|0|0$"
check "a second merge goes in on top" "$($CLI tasks merge 2 | cut -f1)" "^merged$"
check "a conflicting merge backs out and says where" "$($CLI tasks merge 3)" "^conflict	shared.txt$"
check "...leaving the base clean and the task done" "$(git -C "$TR" status --porcelain | wc -l | tr -d ' ')|$($CLI tasks | sed -n 3p | cut -f2)" "^0|done$"
check "...with the conflict on its row" "$($CLI list --json | python3 -c "import json,sys; print([w.get('task') for w in json.load(sys.stdin) if w['name']=='add gamma shared quiet'][0])")" "^Merge conflict in shared.txt"
check "discard throws a task away, worktree and all" "$($CLI tasks discard 3)|$(git -C "$TR" branch --list 'task/*' | wc -l | tr -d ' ')" "^discarded|1$"
check "merging a task that isn't done is refused" "$($CLI tasks merge 3)" "^error: task 3 is discarded"
check "the run's events reach automations" "$($CLI events --once --since $EH | cut -f2 | grep -E '^task-' | sort -u | tr '\n' ' ')" "^task-conflict task-discarded task-done task-merged task-started $"
$CLI tasks merge 4 >/dev/null
printf -- '- [ ] write the notes\n- [ ] tidy up\n' > "$TR/NEXT.md"
check "a supervisor gets told how to run the rest" "$($CLI tasks start "$TR/NEXT.md" --agent "sleep 3; echo" --max 1 --supervisor | cut -f2 | tr '\n' ' ')" "^running queued $"
check "stop drops what hasn't started" "$($CLI tasks stop)" "^stopped	1 queued dropped$"
SV=$($CLI list --json | python3 -c "import json,sys; print([w['panes'][0]['id'] for w in json.load(sys.stdin) if w['name']=='Supervisor'][0])")
i=0; until $CLI read "$SV" | tr -d '\n' | grep -q "You are supervising" || [ $i -gt 40 ]; do sleep 0.25; i=$((i+1)); done
check "...the supervisor in its own workspace, with the commands it needs" "$($CLI read "$SV" | tr -d '\n')" "You are supervising coding agents.*jmux tasks merge <number>"
for w in $($CLI list --json | python3 -c "import json,sys; [print(w['id']) for w in json.load(sys.stdin) if w.get('group') in ('TODO.md','NEXT.md')]"); do $CLI select "$w" >/dev/null; $CLI key w cmd,shift >/dev/null; sleep 0.3; done
check "closing a task's workspace drops the task, so the run can end" "$($CLI tasks | cut -f2 | tr '\n' ' ')" "^discarded discarded $"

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

# 18.0: the simulator: an iOS device's screen in a pane, and `jmux sim run` builds, installs and launches there
cat > "$DIR/xcrun" <<'XCRUN'
#!/bin/sh
# Stand-in xcrun: simctl with three devices (state in files), and xcodebuild that "builds" Demo.app.
Q=${QA_STUBS:-$JMUX_QA_DIR}; echo "$*" >> "$Q/xcrun.log"
st() { cat "$Q/sim-$1" 2>/dev/null || echo Shutdown; }
A=AAAAAAAA-0000-4000-8000-000000000001; B=BBBBBBBB-0000-4000-8000-000000000002; C=CCCCCCCC-0000-4000-8000-000000000003
case "$1 $2" in
  "simctl list") printf '{"devices":{"com.apple.CoreSimulator.SimRuntime.watchOS-10-2":[{"udid":"W","name":"Apple Watch","state":"Shutdown","isAvailable":true}],"com.apple.CoreSimulator.SimRuntime.iOS-17-2":[{"udid":"%s","name":"iPad Air (5th generation)","state":"%s","isAvailable":true},{"udid":"%s","name":"iPhone 15 Pro","state":"%s","isAvailable":true},{"udid":"%s","name":"iPhone 15","state":"%s","isAvailable":true}]}}\n' $C "$(st $C)" $B "$(st $B)" $A "$(st $A)" ;;
  "simctl bootstatus") sleep 0.5; echo Booted > "$Q/sim-$3" ;;
  "simctl io") [ "$(st $3)" = Booted ] || { echo "Unable to take screenshot: Invalid device state: Shutdown" >&2; exit 1; }; eval "f=\${$#}"; cp "$Q/frame.png" "$f" ;;
  "simctl ui") case "$4" in
      content_size) if [ -n "$5" ]; then echo "$5" > "$Q/textsize"; else cat "$Q/textsize" 2>/dev/null || echo large; fi ;;
      *) if [ -n "$5" ]; then echo "$5" > "$Q/appearance"; else cat "$Q/appearance" 2>/dev/null || echo light; fi ;;
    esac ;;
  "simctl launch") [ -f "$Q/nav/HOME.json" ] && cp "$Q/nav/HOME.json" "$Q/ui.json"; [ -n "$SIMCTL_CHILD_JMUX_API" ] && echo "launch env JMUX_API=$SIMCTL_CHILD_JMUX_API" >> "$Q/xcrun.log"; echo "com.example.demo: 4242" ;;
  "simctl spawn") printf '4242\t0\tUIKitApplication:com.example.demo[00b6][rb-legacy]\n' ;;
  "simctl "*) ;;
  "xcodebuild -list") echo '{"project":{"name":"Demo","schemes":["DemoTests","Demo"]}}' ;;
  "xcodebuild "*)
    [ -f BROKEN ] && { echo "/src/Demo/ContentView.swift:3:5: error: cannot find 'Foo' in scope"; echo "/src/Demo/ContentView.swift:3:5: error: cannot find 'Foo' in scope"; echo "** BUILD FAILED **"; exit 65; }
    while [ $# -gt 0 ]; do [ "$1" = -derivedDataPath ] && dd=$2; shift; done
    app="$dd/Build/Products/Debug-iphonesimulator/Demo.app"; mkdir -p "$app"
    printf '<?xml version="1.0" encoding="UTF-8"?>\n<plist version="1.0"><dict><key>CFBundleIdentifier</key><string>com.example.demo</string></dict></plist>\n' > "$app/Info.plist"
    echo "** BUILD SUCCEEDED **" ;;
esac
XCRUN
chmod +x "$DIR/xcrun"; cp site/img/iphone-home.png "$DIR/frame.png"
SA=AAAAAAAA-0000-4000-8000-000000000001; JC="$PWD/$CLI"; EH=$($CLI events head)
check "sim list: iPhones and iPads, newest iOS first, no watches" "$($CLI sim list | cut -f3,4 | tr '\n' ',')" "^iPhone 15	iOS 17.2,iPhone 15 Pro	iOS 17.2,iPad Air (5th generation)	iOS 17.2,$"
check "an unknown device says so" "$($CLI sim open Pixel)" "^error: no simulator matches Pixel (jmux sim list)$"
SO=$($CLI sim open); SP=$(printf '%s' "$SO" | cut -f4)
check "sim open picks the newest iPhone and opens it in a pane" "$(printf '%s' "$SO" | cut -f1-3)" "^$SA	iPhone 15	iOS 17.2$"
i=0; until [ "$(cat "$DIR/sim-$SA" 2>/dev/null)" = Booted ] || [ $i -gt 40 ]; do sleep 0.25; i=$((i+1)); done
check "...booting it headless" "$(grep -c "^simctl bootstatus $SA -b$" "$DIR/xcrun.log")" "^1$"
i=0; until [ "$($CLI browser eval "String(frames)" --pane $SP)" = 1 ] || [ $i -gt 40 ]; do sleep 0.25; i=$((i+1)); done
check "the pane shows the device's screen" "$($CLI browser eval "frames + '|' + s.naturalWidth + '|' + document.title" --pane $SP)" "^1|1179|iPhone 15 · iOS 17.2$"
cp site/img/iphone-pane.png "$DIR/frame.png"
i=0; until [ "$($CLI browser eval "String(frames)" --pane $SP)" = 2 ] || [ $i -gt 40 ]; do sleep 0.25; i=$((i+1)); done
sleep 2.2
check "...follows it as it changes, and sends nothing when it doesn't" "$($CLI browser eval "String(frames)" --pane $SP)" "^2$"
check "sim shot saves a screenshot and prints its path" "$($CLI sim shot "$DIR/shot.png")|$(cmp -s "$DIR/shot.png" site/img/iphone-pane.png && echo same)" "^$DIR/shot.png|same$"
check "sim url opens a link in the app" "$($CLI sim url 'demo://hello')|$(grep -c "^simctl openurl $SA demo://hello$" "$DIR/xcrun.log")" "^ok|1$"
$CLI sim appearance dark >/dev/null
check "sim appearance switches light and dark" "$($CLI sim appearance)" "^dark$"
check "sim statusbar clean sets 9:41 and full bars for store screenshots" "$($CLI sim statusbar clean)|$(grep -c "^simctl status_bar $SA override --time 9:41" "$DIR/xcrun.log")" "^ok|1$"
$CLI browser click Screenshot --pane $SP >/dev/null; sleep 1
$CLI events --once --since $EH | grep sim-shot > "$DIR/ev.txt"; cat "$DIR/ev.txt" >&2
check "the pane's Screenshot button saves one and copies it" "$(grep -c '/sim/shots/iPhone-15-.*\.png' "$DIR/ev.txt")" "^1$"
mkdir -p "$DIR/Demo/Demo.xcodeproj" "$DIR/empty"
SR=$(cd "$DIR/Demo" && JMUX_SIM_SETTLE=0 $JC sim run)
check "sim run builds the project's app scheme for that device" "$(grep -c -- "-project Demo.xcodeproj -scheme Demo -configuration Debug -destination id=$SA" "$DIR/xcrun.log")|$(printf '%s\n' "$SR" | head -1)" "^1|Building Demo for iPhone 15…$"
check "...installs and launches it, and hands back a screenshot" "$(grep -c "^simctl install $SA .*/Demo.app$" "$DIR/xcrun.log")$(grep -c "^simctl launch --terminate-running-process $SA com.example.demo$" "$DIR/xcrun.log")|$(printf '%s\n' "$SR" | sed -n 2p)|$(test -f "$(printf '%s\n' "$SR" | sed -n 3p)" && echo png)" "^11|Launched com.example.demo on iPhone 15. Screenshot:|png$"
touch "$DIR/Demo/BROKEN"; SR=$(cd "$DIR/Demo" && JMUX_SIM_SETTLE=0 $JC sim run); SX=$?
check "a failed build prints just its errors" "$SX|$(printf '%s\n' "$SR" | sed -n 2,3p | tr '\n' '~')" "^1|/src/Demo/ContentView.swift:3:5: error: cannot find 'Foo' in scope~\*\* BUILD FAILED \*\*~$"
check "...and where the full log is" "$(printf '%s\n' "$SR" | tail -1)" "^Build failed. Full log: .*/build.log$"
check "no project, no build" "$(cd "$DIR/empty" && $JC sim run)" "^error: no Xcode project in .*/empty$"
echo Shutdown > "$DIR/sim-$SA"
i=0; until [ "$($CLI browser eval "st.textContent" --pane $SP)" = "Shut down" ] || [ $i -gt 40 ]; do sleep 0.25; i=$((i+1)); done
check "a simulator shut down elsewhere says so, with a Boot button" "$($CLI browser eval "st.textContent + '|' + document.getElementById('boot').hidden + '|' + msg.textContent" --pane $SP)" "^Shut down|false|This simulator isn't running.$"
$CLI browser click Boot --pane $SP >/dev/null
i=0; until [ "$($CLI browser eval "st.textContent" --pane $SP)" = "iOS 17.2" ] || [ $i -gt 40 ]; do sleep 0.25; i=$((i+1)); done
check "...which boots it and brings the screen back" "$($CLI browser eval "st.textContent + '|' + s.hidden + '|' + msg.textContent" --pane $SP)" "^iOS 17.2|false|$"
check "sim open by name" "$($CLI sim open pro | cut -f2)" "^iPhone 15 Pro$"
$CLI sim close >/dev/null; $CLI sim close >/dev/null
check "sim close closes the pane" "$($CLI sim close)" "^error: no simulator pane$"
SP=$($CLI sim open | cut -f4)
i=0; until [ "$($CLI browser eval "String(frames)" --pane $SP)" = 1 ] || [ $i -gt 40 ]; do sleep 0.25; i=$((i+1)); done
check "a device that's already up shows at once (the page may still be loading)" "$($CLI browser eval "String(frames)" --pane $SP)" "^1$"
# 19.0: touch the simulator: taps, swipes, typing, keys and buttons, from the CLI and in the pane
cat > "$DIR/simhid" <<'HID'
#!/bin/sh
# Stand-in jmux-simhid: a 1179x2556 3x screen; it logs each command.
Q=${QA_STUBS:-$JMUX_QA_DIR}
[ -f "$Q/HIDFAIL" ] && { echo "error can't reach the simulator: no HID client"; exit 1; }
echo "$1" >> "$Q/hid-starts.log"; echo "ready 1179 2556 3"
while IFS= read -r l; do
  if [ "$l" = ui ]; then
    if [ -f "$Q/UIFAIL" ]; then echo "soft no app on screen answered (is the simulator still starting?)"; else echo "ok $(cat "$Q/ui.json" 2>/dev/null || echo '[]')"; fi
  else
    echo "$l" >> "$Q/hid.log"
    # A fake app with screens (35.0): a tap on a named element whose screen is in nav/ goes there.
    case "$l" in "tap "*) [ -d "$Q/nav" ] && python3 - "$Q" "$l" <<'PY'
import json, os, sys
q, w = sys.argv[1], sys.argv[2].split()
x, y = float(w[1]) * 393, float(w[2]) * 852
els = json.load(open(q + "/ui.json"))
hit = [e for e in els if e.get("depth", 0) > 0 and e["frame"][0] <= x <= e["frame"][0] + e["frame"][2] and e["frame"][1] <= y <= e["frame"][1] + e["frame"][3]]
f = os.path.join(q, "nav", hit[-1]["label"] + ".json") if hit else ""
if f and os.path.exists(f): open(q + "/ui.json", "w").write(open(f).read())
PY
      ;; esac
    echo ok
  fi
done
HID
chmod +x "$DIR/simhid"; : > "$DIR/hid.log"
hid() { tail -n "${1:-1}" "$DIR/hid.log" | tr '\n' ','; }
hidwait() { i=0; until [ "$(wc -l < "$DIR/hid.log" | tr -d ' ')" -ge "$1" ] || [ $i -gt 40 ]; do sleep 0.1; i=$((i+1)); done; }
check "sim size: the screen in points" "$($CLI sim size)" "^393x852 points$"
check "sim tap takes points" "$($CLI sim tap 196.5 426)|$(hid)" "^ok|tap 0.5000 0.5000,$"
check "...or percentages, and a hold in ms" "$($CLI sim tap 25% 75% 500)|$(hid)" "^ok|tap 0.2500 0.7500 500,$"
check "...and says so when it's off the screen" "$($CLI sim tap 500 100)" "^error: sim tap X Y \[ms\]: points inside 393x852 points, or percentages like 50% 80%$"
check "sim swipe up scrolls" "$($CLI sim swipe up)|$(hid)" "^ok|swipe 0.5000 0.7000 0.5000 0.3000,$"
check "sim swipe between two points" "$($CLI sim swipe 10 20 30 40 200)|$(hid)" "^ok|swipe 0.0254 0.0235 0.0763 0.0469 200,$"
check "sim type types on a US keyboard, with shift" "$($CLI sim type 'Hi there!')|$(hid 9)" "^ok|key 11 1,key 12 0,key 44 0,key 23 0,key 11 0,key 8 0,key 21 0,key 8 0,key 30 1,$"
check "...tabs and newlines too" "$($CLI sim type "$(printf 'a\tb\nc')")|$(hid 5)" "^ok|key 4 0,key 43 0,key 5 0,key 40 0,key 6 0,$"
HL=$(wc -l < "$DIR/hid.log")
check "...and types none of it when a character can't be typed" "$($CLI sim type 'café')|$(($(wc -l < "$DIR/hid.log") - HL))" "^error: can't type é: only what a US keyboard types (letters, digits, punctuation)|0$"
check "sim key presses one key by name" "$($CLI sim key return)|$(hid)" "^ok|key 40 0,$"
check "...and lists the names it knows" "$($CLI sim key hyper)" "^error: sim key <name>: backspace, delete, down,"
check "sim button home" "$($CLI sim button home)|$(hid)" "^ok|button home,$"
check "...only real buttons" "$($CLI sim button power)" "^error: sim button home|lock|side|siri$"
check "one helper per device, started once" "$(cat "$DIR/hid-starts.log" | tr '\n' ',')" "^$SA,$"
HL=$(wc -l < "$DIR/hid.log")
$CLI browser eval "const r = s.getBoundingClientRect(), o = {clientX: r.left + r.width / 2, clientY: r.top + r.height / 4, button: 0, pointerId: 1, bubbles: true}; s.dispatchEvent(new PointerEvent('pointerdown', o)); s.dispatchEvent(new PointerEvent('pointerup', o)); 'ok'" --pane $SP >/dev/null
hidwait $((HL + 2))
check "a click on the pane's screen taps the device there" "$(hid 2)" "^down 0\.[45][09][0-9][0-9] 0\.2[45][0-9][0-9],up 0\.[45][09][0-9][0-9] 0\.2[45][0-9][0-9],$"
HL=$(wc -l < "$DIR/hid.log")
$CLI browser eval "for (const k of [{key: 'a', metaKey: true}, {key: 'Q', shiftKey: true}, {key: 'Enter'}, {key: 'Shift'}]) document.dispatchEvent(new KeyboardEvent('keydown', Object.assign({bubbles: true}, k))); 'ok'" --pane $SP >/dev/null
hidwait $((HL + 2)); sleep 0.3
check "typing in the pane types on the device; ⌘ keys stay jmux's" "$(($(wc -l < "$DIR/hid.log") - HL))|$(hid 2)" "^2|key 20 1,key 40 0,$"
$CLI browser click Home --pane $SP >/dev/null; hidwait $((HL + 3))
check "the pane's Home button" "$(hid)" "^button home,$"
pkill -f "$DIR/simhid" 2>/dev/null; sleep 0.5; touch "$DIR/HIDFAIL"
check "a helper that can't reach the device says why" "$($CLI sim tap 1 1)" "^error: can't reach the simulator: no HID client$"
rm -f "$DIR/HIDFAIL"
check "...and the next command starts a fresh one" "$($CLI sim tap 1 1)|$(wc -l < "$DIR/hid-starts.log" | tr -d ' ')" "^ok|2$"
# 20.0: what's on the simulator's screen, by name: sim ui, tap and fill by label, wait, and Inspect in the pane
uij() { printf '[{"role":"Application","label":"Demo","value":"","id":"","frame":[0,0,393,852],"depth":0},%s{"role":"TextField","label":"Email","value":"","id":"email","frame":[24,300,345,44],"depth":1},{"role":"StaticText","label":"Paste Link","value":"","id":"","frame":[24,600,100,20],"depth":1},{"role":"Button","label":"Paste Link","value":"","id":"paste","frame":[24,722,345,80],"depth":1},{"role":"Button","label":"Scan Code","value":"","id":"","frame":[24,630,345,80],"depth":1},{"role":"Other","label":"","value":"","id":"","frame":[0,0,0,0],"depth":1}%s]' "$1" "$2" > "$DIR/ui.json.tmp" && mv "$DIR/ui.json.tmp" "$DIR/ui.json"; }
uij '{"role":"StaticText","label":"Sign in","value":"","id":"","frame":[24,100,345,40],"depth":1},' ''
check "sim ui lists what's on screen: role, label, id, frame" "$($CLI sim ui | tr '\n' '~')" '^Application "Demo" 0,0 393x852~  StaticText "Sign in" 24,100 345x40~  TextField "Email" #email 24,300 345x44~  StaticText "Paste Link" 24,600 100x20~  Button "Paste Link" #paste 24,722 345x80~  Button "Scan Code" 24,630 345x80~$'
check "...or the JSON" "$($CLI sim ui --json)" '^\[{"role":"Application","label":"Demo"'
check "sim tap by label taps its middle, the button before the text" "$($CLI sim tap Paste Link)|$(hid)" '^tapped Button "Paste Link" at 197,762|tap 0.5000 0.8944,$'
check "...by accessibility id" "$($CLI sim tap paste)" '^tapped Button "Paste Link" at 197,762$'
check "...or a label that contains it" "$($CLI sim tap scan)|$(hid)" '^tapped Button "Scan Code" at 197,670|tap 0.5000 0.7864,$'
check "...and says what is there when nothing matches" "$($CLI sim tap Nope)" '^error: nothing called "Nope" on screen (on screen: Email, Paste Link, Scan Code)$'
check "sim fill taps the field, selects what's in it and types over it" "$($CLI sim fill Email 'me@x.co')|$(hid 9)" '^filled TextField "Email"|tap 0.5000 0.3779,key 4 2,key 16 0,key 8 0,key 31 1,key 27 0,key 55 0,key 6 0,key 18 0,$'
(sleep 1; uij '{"role":"StaticText","label":"Welcome back","value":"","id":"","frame":[24,100,345,40],"depth":1},' '') &
check "sim wait waits for something to show up" "$($CLI sim wait Welcome back --timeout 5)" '^found StaticText "Welcome back" at 197,120$'
(sleep 1; uij '' '') &
check "...or to go away" "$($CLI sim wait welcome --gone --timeout 5)" '^gone$'
check "...and gives up after the timeout" "$($CLI sim wait Nope --timeout 1)" '^error: after 1s, nothing called "Nope" (on screen: Email, Paste Link, Scan Code)$'
HS=$(wc -l < "$DIR/hid-starts.log"); touch "$DIR/UIFAIL"
check "an app that doesn't answer says so" "$($CLI sim ui)" '^error: no app on screen answered (is the simulator still starting?)$'
rm -f "$DIR/UIFAIL"
check "...and keeps the helper" "$($CLI sim ui | head -1)|$(($(wc -l < "$DIR/hid-starts.log") - HS))" '^Application "Demo" 0,0 393x852|0$'
EH=$($CLI events head)
$CLI browser click Inspect --pane $SP >/dev/null
i=0; until [ "$($CLI browser eval "String(document.querySelectorAll('.el').length)" --pane $SP)" = 4 ] || [ $i -gt 40 ]; do sleep 0.25; i=$((i+1)); done
check "Inspect outlines each labelled element on the screen" "$($CLI browser eval "[...document.querySelectorAll('.el')].map(e => e.dataset.l).join(',') + '|' + document.getElementById('insp').className" --pane $SP)" '^TextField "Email",StaticText "Paste Link",Button "Paste Link",Button "Scan Code"|on$'
check "...where they are" "$($CLI browser eval "const b = document.querySelectorAll('.el')[2].style; [b.left, b.top, b.width].map(v => parseFloat(v).toFixed(1)).join(',')" --pane $SP)" '^6.1,84.7,87.8$'
$CLI browser eval "document.querySelectorAll('.el')[2].click(); 'ok'" --pane $SP >/dev/null; sleep 0.5
check "...and a click copies the command that taps it" "$($CLI events --once --since $EH | grep sim-copy | cut -f5)" '^jmux sim tap "Paste Link"$'
$CLI browser click Inspect --pane $SP >/dev/null; sleep 0.3
check "...until Inspect is off" "$($CLI browser eval "String(document.querySelectorAll('.el').length)" --pane $SP)" '^0$'
$CLI sim close >/dev/null
check "File → Open Simulator is in the palette" "$($CLI palette 'open simulator' | grep -c 'Open Simulator')" "^1$"

# 21.0: Mac apps by name: an agent reads an app's windows, clicks, fills, types and picks menu items, never moving the mouse
cat > "$DIR/ax" <<'AX'
#!/bin/sh
# Stand-in jmux-ax: Notes (no windows), TextEdit (a window from axui.json) and two apps that are off limits.
Q=${QA_STUBS:-$JMUX_QA_DIR}
echo start >> "$Q/ax-starts.log"; echo ready
while IFS= read -r l; do
  echo "$l" >> "$Q/ax.log"
  if [ "$l" = apps ]; then
    echo 'ok [{"name":"Notes","bundle":"com.apple.Notes","pid":501,"front":false,"hidden":true},{"name":"TextEdit","bundle":"com.apple.TextEdit","pid":502,"front":true,"hidden":false},{"name":"System Settings","bundle":"com.apple.systempreferences","pid":503,"front":false,"hidden":false},{"name":"jmux","bundle":"com.jaybulb.jmux","pid":504,"front":false,"hidden":false},{"name":"Clock Bar","bundle":"com.example.clockbar","pid":505,"front":false,"hidden":false,"menubar":true}]'
  elif [ "$l" = trusted ]; then
    if [ -f "$Q/UNTRUSTED" ]; then echo "ok no"; else echo "ok yes"; fi
  elif [ -f "$Q/UNTRUSTED" ]; then echo "error untrusted"
  else case "$l" in
    "ui 502 menus") echo 'ok [{"role":"MenuBar","label":"","value":"","id":"","frame":[0,0,1440,24],"depth":0},{"role":"MenuBarItem","label":"File","value":"","id":"","frame":[60,0,40,24],"depth":1}]' ;;
    "ui 502") echo "ok $(cat "$Q/axui.json")" ;;
    "ui 501"|"ui 505") echo "ok []" ;;
    "press 502:7") echo "ok select" ;;
    press*) if [ -f "$Q/STALE" ]; then rm -f "$Q/STALE"; echo "soft stale"; else echo "ok press"; fi ;;
    "menu 502 File > Save") echo "ok File > Save…" ;;
    menu*) echo 'soft no "Nope" in File: New, Open…, Save…' ;;
    shot*) if [ -f "$Q/NOSCREEN" ]; then echo "error screen"; elif [ -f "$Q/mac.png" ]; then cp "$Q/mac.png" "${l#shot 502 }"; echo ok; else printf png > "${l#shot 502 }"; echo ok; fi ;;
    *) echo ok ;;
  esac; fi
done
AX
chmod +x "$DIR/ax"; : > "$DIR/ax.log"
axj() { printf '[{"role":"Window","label":"Untitled","value":"","id":"","frame":[100,100,600,400],"depth":0},{"role":"Button","label":"close button","value":"","id":"_XCUI:CloseWindow","frame":[108,104,14,16],"depth":1},{"role":"TextField","label":"Name","value":"","id":"name","frame":[120,150,300,22],"depth":1},{"role":"CheckBox","label":"Bold","value":"0","id":"","frame":[120,180,60,18],"depth":1},{"role":"Button","label":"Save","value":"","id":"save","frame":[500,450,80,24],"depth":1},{"role":"Button","label":"Delete","value":"","id":"","frame":[400,450,80,24],"depth":1,"enabled":false},{"role":"Row","label":"","value":"","id":"","frame":[120,220,300,20],"depth":1},{"role":"StaticText","label":"Chapter One","value":"","id":"","frame":[124,222,100,16],"depth":2}%s]' "$1" > "$DIR/axui.json"; }
axj ''
ax() { tail -n "${1:-1}" "$DIR/ax.log" | tr '\n\037' ',|'; }
MP=$(field 1)
check "mac apps lists what's running, and what's off limits" "$($CLI mac apps | tr '\n\t' '~ ')" '^Notes com.apple.Notes 501 hidden~TextEdit com.apple.TextEdit 502 front~System Settings com.apple.systempreferences 503 off limits~jmux com.jaybulb.jmux 504 off limits~$'
check "mac ui lists the window: role, label, value, id, frame" "$($CLI mac ui TextEdit | tr '\n' '~')" '^Window "Untitled" 100,100 600x400~  Button "close button" #_XCUI:CloseWindow 108,104 14x16~  TextField "Name" #name 120,150 300x22~  CheckBox "Bold" = "0" 120,180 60x18~  Button "Save" #save 500,450 80x24~  Button "Delete" 400,450 80x24 dimmed~  Row 120,220 300x20~    StaticText "Chapter One" 124,222 100x16~$'
check "...or the JSON, or the menu bar, by part of the app's name" "$($CLI mac ui TextEdit --json | cut -c1-17)|$($CLI mac ui text --menus | tr '\n' '~')|$(ax)" '^\[{"role":"Window"|MenuBar 0,0 1440x24~  MenuBarItem "File" 60,0 40x24~|ui 502 menus,$'
EH=$($CLI events head)
check "mac click presses a button by name, without the mouse" "$(JMUX_PANE_ID=$MP $CLI mac click TextEdit Save)|$(ax 2)" '^clicked Button "Save" in TextEdit|ui 502,press 502:4,$'
check "...and the agent's pane says so" "$($CLI flash)" '^TextEdit: clicked Button "Save"$'
check "...as a mac event" "$($CLI events --once --since $EH | grep -m1 mac | cut -f5)" '^TextEdit: clicked Button "Save"$'
check "...by accessibility id" "$($CLI mac click TextEdit _xcui:closewindow)" '^clicked Button "close button" in TextEdit$'
check "...text inside a row selects the row" "$($CLI mac click TextEdit Chapter One)|$(ax)" '^selected StaticText "Chapter One" in TextEdit|press 502:7,$'
check "...and says what's there when nothing matches" "$($CLI mac click TextEdit Nope)" '^error: nothing called "Nope" in TextEdit (there: close button, Name, Bold, Save, Delete)$'
touch "$DIR/STALE"
check "a window that changed is read again before giving up" "$($CLI mac click TextEdit Save)|$(ax 4)" '^clicked Button "Save" in TextEdit|ui 502,press 502:4,ui 502,press 502:4,$'
check "mac fill puts text in a field" "$($CLI mac fill TextEdit Name 'Ada Lovelace')|$(ax)" '^filled TextField "Name" in TextEdit|set 502:2 Ada Lovelace,$'
check "mac type types at the app's cursor, newlines too" "$($CLI mac type TextEdit "$(printf 'Dear Ada,\nhi')")|$(ax)" '^ok|type 502 Dear Ada,|hi,$'
check "mac key sends a key with modifiers" "$($CLI mac key TextEdit cmd+shift+s)|$(ax)|$($CLI mac key TextEdit return)|$(ax)" '^ok|key 502 1 3,|ok|key 502 36 0,$'
check "...and says which keys it knows" "$($CLI mac key TextEdit hyper+x)" '^error: mac key <app> <key>: a name (return, tab, escape'
check "mac menu chooses a menu item by its path" "$($CLI mac menu TextEdit 'File > Save')" '^chose File > Save… in TextEdit$'
check "...or lists what that menu has" "$($CLI mac menu TextEdit 'File > Nope')" '^error: no "Nope" in File: New, Open…, Save…$'
(sleep 1; axj ',{"role":"StaticText","label":"Saved","value":"","id":"","frame":[124,400,60,16],"depth":1}') &
check "mac wait waits for something to show up" "$($CLI mac wait TextEdit Saved --timeout 5)" '^found StaticText "Saved" at 154,408$'
(sleep 1; axj '') &
check "...or to go away" "$($CLI mac wait TextEdit saved --gone --timeout 5)" '^gone$'
check "...and gives up after the timeout" "$($CLI mac wait TextEdit Nope --timeout 1)" '^error: after 1s, nothing called "Nope" in TextEdit'
check "System Settings is off limits" "$($CLI mac click 'System Settings' Privacy)" '^error: System Settings is off limits to agents (System Settings)$'
check "...and so is jmux" "$($CLI mac ui jmux)" '^error: jmux is off limits to agents (jmux itself)$'
check "an app that isn't running" "$($CLI mac ui Photoshop)" '^error: no app called "Photoshop" is running (open: Notes, TextEdit)$'
check "an app with no windows" "$($CLI mac ui Notes)" '^error: Notes has no windows open$'
check "a menu bar app isn't listed, but answers to its name" "$($CLI mac apps | grep -c Clock)|$($CLI mac ui clock bar)|$(ax)" '^0|error: Clock Bar has no windows open|ui 505,$'
check "mac shot takes a picture of the app's window" "$($CLI mac shot TextEdit "$DIR/te.png")|$(cat "$DIR/te.png")" "^$DIR/te.png|png$"
touch "$DIR/NOSCREEN"
check "...and says which permission it needs" "$($CLI mac shot TextEdit "$DIR/te2.png")" '^error: a picture needs Screen Recording access: turn on jmux in System Settings > Privacy & Security > Screen Recording$'
rm -f "$DIR/NOSCREEN"; touch "$DIR/UNTRUSTED"; AS=$(wc -l < "$DIR/ax-starts.log")
check "without Accessibility access it says how to get it" "$($CLI mac click TextEdit Save)" '^error: jmux needs Accessibility access to use your Mac apps: run jmux mac allow$'
check "...mac allow says where" "$($CLI mac allow)" '^Turn on jmux in System Settings > Privacy & Security > Accessibility, then try again'
rm -f "$DIR/UNTRUSTED"
check "...and once it's on, the next command works" "$($CLI mac allow)|$($CLI mac click TextEdit Save)|$(($(wc -l < "$DIR/ax-starts.log") - AS))" '^jmux can use your Mac apps.|clicked Button "Save" in TextEdit|[12]$'
check "mac log: what agents did, newest last" "$($CLI mac log | wc -l | tr -d ' ')|$($CLI mac log | tail -1 | cut -f2,3 | tr '\t' '~')" '^10|TextEdit~clicked Button "Save"$'

# 22.0: flows: sim and mac steps in a text file, replayed and checked; saved from an agent's steps or recorded in the pane
mkdir -p "$DIR/qaflows"; uij '' ''; axj ''; JMUX_PANE_ID=$MP $CLI flow save "$DIR/qaflows/before.flow" >/dev/null
SP=$($CLI sim open | cut -f4)
i=0; until [ "$($CLI browser eval "String(frames > 0)" --pane $SP)" = true ] || [ $i -gt 40 ]; do sleep 0.25; i=$((i+1)); done
printf '# QA\nsim tap "Paste Link"\nsim fill Email "me@x.co"\n\njmux sim key return\nsim wait Scan --timeout 2\nmac click TextEdit Save\nmac fill TextEdit Name "Ada L"\nsleep 0.1\n' > "$DIR/qaflows/ok.flow"
check "flow run replays each step" "$($CLI flow run "$DIR/qaflows/ok.flow" | tr '\n' '~')" '^✓ 1 sim tap "Paste Link"~✓ 2 sim fill Email "me@x.co"~✓ 3 jmux sim key return~✓ 4 sim wait Scan --timeout 2~✓ 5 mac click TextEdit Save~✓ 6 mac fill TextEdit Name "Ada L"~✓ 7 sleep 0.1~PASS 7/7 steps in [0-9.]*s~$'
check "...really sending them" "$(hid 2)|$(ax)" '^key 18 0,key 40 0,|set 502:2 Ada L,$'
printf 'sim tap Later\n' > "$DIR/qaflows/later.flow"; (sleep 1; uij '{"role":"Button","label":"Later","value":"","id":"","frame":[24,400,345,44],"depth":1},' '') &
check "a step waits a moment for its element (a sheet still sliding in)" "$($CLI flow run "$DIR/qaflows/later.flow" | tr '\n' '~')|$(hid)" '^✓ 1 sim tap Later~PASS 1/1 steps in [1-4]\.[0-9]s~|tap 0\.5000 0\.4953,$'
(for y in 700 640 580 520 460 400; do uij "{\"role\":\"Button\",\"label\":\"Later\",\"value\":\"\",\"id\":\"\",\"frame\":[24,$y,345,44],\"depth\":1}," ''; sleep 0.08; done) & MV=$!
sleep 0.05; check "a tap by name waits for its element to stop moving (iOS drops taps mid-animation)" "$($CLI sim tap Later)|$(hid)" '^tapped Button "Later" at 197,422|tap 0\.5000 0\.4953,$'
wait $MV; uij '' ''
printf 'sim tap Scan Code\nsim wait Nope --timeout 1\nsim tap Email\n' > "$DIR/qaflows/bad.flow"
HL=$(wc -l < "$DIR/hid.log")
FO=$($CLI flow run "$DIR/qaflows/bad.flow"); FS=$?
check "a step that fails stops the flow, with why and a screenshot" "$(printf '%s' "$FO" | tr '\n' '~')|$FS|$(($(wc -l < "$DIR/hid.log") - HL))" '^✓ 1 sim tap Scan Code~✗ 2 sim wait Nope --timeout 1~    after 1s, nothing called "Nope" (on screen: Email, Paste Link, Scan Code)~FAIL at step 2 of 3 (line 2) · screenshot: .*/flows/bad-[0-9-]*\.png|1|1$'
check "...and the screenshot is there" "$(test -f "$(printf '%s' "$FO" | sed -n 's/.*screenshot: //p')" && echo png)" '^png$'
HL=$(wc -l < "$DIR/hid.log")
printf 'sim tap "Paste Link\n' > "$DIR/qaflows/q.flow"; printf 'sim tap Email\nsim launch rocket\n' > "$DIR/qaflows/sub.flow"; printf 'rm -rf /\n' > "$DIR/qaflows/sh.flow"
check "a flow that doesn't parse runs nothing and says which line" "$($CLI flow run "$DIR/qaflows/q.flow")|$($CLI flow run "$DIR/qaflows/sub.flow")|$($CLI flow run "$DIR/qaflows/sh.flow")|$(($(wc -l < "$DIR/hid.log") - HL))" '^error: line 1: a quote isn.t closed|error: line 2: sim launch isn.t a flow step (steps: tap, swipe, type, fill, key, button, wait, expect, audit, mock, perf, match, shot, url, appearance, statusbar, ui)|error: line 1: steps start with sim, mac, browser, mock, perf or sleep|0$'
printf 'sim shot pic.png\n' > "$DIR/qaflows/shot.flow"
check "files in a flow are next to it" "$($CLI flow run "$DIR/qaflows/shot.flow" | head -1)|$(test -f "$DIR/qaflows/pic.png" && echo png)" "^✓ 1 sim shot pic.png|png$"
JMUX_PANE_ID=$MP $CLI sim tap Paste Link >/dev/null; JMUX_PANE_ID=$MP $CLI sim type "$(printf 'hi "you"\nok')" >/dev/null
JMUX_PANE_ID=$MP $CLI sim wait Nope --timeout 1 >/dev/null; JMUX_PANE_ID=$MP $CLI sim wait Email --timeout 3 >/dev/null
JMUX_PANE_ID=$MP $CLI mac click TextEdit Save >/dev/null; JMUX_PANE_ID=$MP $CLI sim ui >/dev/null
check "flow steps: what this pane ran that worked, as flow lines" "$(JMUX_PANE_ID=$MP $CLI flow steps | tr '\n' '~')" '^sim tap "Paste Link"~sim type "hi \\"you\\"\\nok"~sim wait Email --timeout 3~mac click TextEdit Save~$'
check "flow save writes them" "$(JMUX_PANE_ID=$MP $CLI flow save "$DIR/qaflows/agent.flow")|$(head -1 "$DIR/qaflows/agent.flow" | cut -c1-29)" "^saved 4 steps to $DIR/qaflows/agent.flow|# Saved from an agent's steps$"
check "...and they run back" "$($CLI flow run "$DIR/qaflows/agent.flow" | tail -1)" '^PASS 4/4 steps in'
check "...once: then there's nothing to save" "$(JMUX_PANE_ID=$MP $CLI flow save "$DIR/qaflows/again.flow")" "^error: nothing to save yet"
JMUX_PANE_ID=$MP $CLI sim key return >/dev/null
check "...and it never writes over a flow" "$(JMUX_PANE_ID=$MP $CLI flow save "$DIR/qaflows/agent.flow")" "^error: $DIR/qaflows/agent.flow already exists$"
touch_at() { $CLI browser eval "const r = s.getBoundingClientRect(), p = (x, y) => ({clientX: r.left + r.width * x, clientY: r.top + r.height * y, button: 0, pointerId: 1, bubbles: true}); s.dispatchEvent(new PointerEvent('pointerdown', p($1, $2))); s.dispatchEvent(new PointerEvent('pointermove', p(${3:-$1}, ${4:-$2}))); s.dispatchEvent(new PointerEvent('pointerup', p(${3:-$1}, ${4:-$2}))); 'ok'" --pane $SP >/dev/null; sleep 0.6; }
check "flow record starts recording the pane" "$($CLI flow record)|$($CLI browser eval "document.getElementById('rec').className + ' ' + document.getElementById('rec').textContent" --pane $SP)" '^recording .*: use it in its pane, then jmux flow stop|on Stop$'
touch_at 0.5 0.8944
$CLI browser eval "for (const k of ['a', 'b', 'Enter']) document.dispatchEvent(new KeyboardEvent('keydown', {key: k, bubbles: true})); 'ok'" --pane $SP >/dev/null
touch_at 0.5 0.05; touch_at 0.5 0.7 0.5 0.3
$CLI browser click Home --pane $SP >/dev/null; sleep 0.3
check "...your taps become steps by name, else points; typing, keys, swipes and Home too" "$($CLI flow stop "$DIR/qaflows/rec.flow")|$(grep -v '^#' "$DIR/qaflows/rec.flow" | tr '\n' '~')" "^saved $DIR/qaflows/rec.flow|sim tap \"Paste Link\"~sim type ab~sim key return~sim tap 19[5-8] 4[1-4]~sim swipe 19[5-8] 59[3-8] 19[5-8] 25[3-8]~sim button home~$"
check "...while still working the device" "$(hid 2)" '^up 0\.[45][09][0-9][0-9] 0\.[23][09][0-9][0-9],button home,$'
check "...and the button is back to Record" "$($CLI browser eval "document.getElementById('rec').textContent" --pane $SP)|$($CLI flow stop)" '^Record|error: not recording (jmux flow record)$'
EH=$($CLI events head)
$CLI browser click Record --pane $SP >/dev/null; sleep 0.3; touch_at 0.5 0.378; $CLI browser click Stop --pane $SP >/dev/null
i=0; until $CLI events --once --since $EH | grep -q flow-saved || [ $i -gt 20 ]; do sleep 0.25; i=$((i+1)); done
RF=$($CLI events --once --since $EH | grep flow-saved | cut -f5)
check "the pane's Record and Stop save to the workspace's flows folder" "$RF|$(grep -v '^#' "$RF" 2>/dev/null)" '/flows/recording-[0-9-]*\.flow|sim tap Email$'
rm -f "${RF:?}"; rmdir "$(dirname "$RF")" 2>/dev/null
check "sim expect checks the simulator's screen: text, how many" "$({ $CLI sim expect text Email; $CLI sim expect count Nope 1; echo "rc=$?"; } | tr '\n' '~')" '^ok~error: expected 1 called "Nope", there are 0~rc=1~$'
check "a missed label on the simulator names the closest one" "$($CLI sim tap "Scan Codes" 2>&1)" 'nothing called "Scan Codes" on screen (on screen: [^)]*); did you mean "Scan Code"?$'
$CLI sim close >/dev/null

# 23.0: visual checks: sim match compares the screen with a saved picture, leaving out the status bar; a diff when it changed
mkpng() { python3 - "$@" <<'PY'
import sys, zlib, struct
path, w, h = sys.argv[1], int(sys.argv[2]), int(sys.argv[3])
x0, y0, x1, y1 = map(int, sys.argv[4].split(',')) if len(sys.argv) > 4 else (0, 0, 0, 0)
rows = b''.join(b'\x00' + b''.join(b'\xe0\x30\x30\xff' if x0 <= x < x1 and y0 <= y < y1 else b'\xf0\xf0\xf5\xff' for x in range(w)) for y in range(h))
chunk = lambda t, d: struct.pack('>I', len(d)) + t + d + struct.pack('>I', zlib.crc32(t + d) & 0xffffffff)
open(path, 'wb').write(b'\x89PNG\r\n\x1a\n' + chunk(b'IHDR', struct.pack('>IIBBBBB', w, h, 8, 6, 0, 0, 0)) + chunk(b'IDAT', zlib.compress(rows)) + chunk(b'IEND', b''))
PY
}
cp "$DIR/frame.png" "$DIR/frame.orig.png"; mkpng "$DIR/frame.png" 100 200
check "sim match saves the first picture as the baseline" "$($CLI sim match "$DIR/look/home.png")|$(cmp -s "$DIR/frame.png" "$DIR/look/home.png" && echo same)" '^saved home.png as the baseline: the next match compares with it|same$'
check "...then matches it" "$($CLI sim match "$DIR/look/home.png")" '^matches home.png (0.0% differs)$'
mkpng "$DIR/frame.png" 100 200 40,90,52,121
check "a change fails, with what changed beside the baseline" "$($CLI sim match "$DIR/look/home.png")|$(ls "$DIR/look" | tr '\n' ' ')" "^error: 2.0% of the screen differs from home.png, more than 0.50% (diff: $DIR/look/home.diff.png, now: $DIR/look/home.new.png); --update accepts it|home.diff.png home.new.png home.png $"
check "...the diff is the screen's size" "$(sips -g pixelWidth -g pixelHeight "$DIR/look/home.diff.png" | awk '/pixel/ {print $2}' | tr '\n' 'x')" '^100x200x$'
check "...within --tolerance it passes, and the diff goes" "$($CLI sim match "$DIR/look/home.png" --tolerance 3%)|$(ls "$DIR/look" | tr '\n' ' ')" '^matches home.png (2.0% differs)|home.png $'
mkpng "$DIR/frame.png" 100 200 0,0,100,10
check "the status bar doesn't count, unless --all" "$($CLI sim match "$DIR/look/home.png")|$($CLI sim match "$DIR/look/home.png" --all | sed 's/ from .*//')" '^matches home.png (0.0% differs)|error: 5.0% of the screen differs$'
check "--update takes the screen as the baseline" "$($CLI sim match "$DIR/look/home.png" --update)|$($CLI sim match "$DIR/look/home.png" --all)" '^updated home.png|matches home.png (0.0% differs)$'
mkpng "$DIR/frame.png" 50 50
check "a different size says so" "$($CLI sim match "$DIR/look/home.png")" '^error: the screen is 50x50 and home.png is 100x200: match it on the same device, or --update$'
mkpng "$DIR/frame.png" 100 200 0,0,100,10
printf 'sim match look/home.png --all\n' > "$DIR/m.flow"
check "sim match is a flow step, next to the flow" "$($CLI flow run "$DIR/m.flow" | tr '\n' '~')" '^✓ 1 sim match look/home.png --all~PASS 1/1'
mkpng "$DIR/mac.png" 80 60
check "mac match does the same for an app's window" "$($CLI mac match TextEdit "$DIR/look/te.png")|$($CLI mac match TextEdit "$DIR/look/te.png")" '^saved te.png as the baseline: the next match compares with it|matches te.png (0.0% differs)$'
cp "$DIR/frame.orig.png" "$DIR/frame.png"; rm -f "$DIR/mac.png"

# 24.0: jmux test runs a folder of flows, a line each, a JUnit report and GitHub annotations; a hidden jmux of its own when none is running
uij '' ''; mkdir -p "$DIR/t/sub" "$DIR/t0"
printf 'sim tap "Paste Link"\n' > "$DIR/t/ok.flow"; printf 'sim wait Email --timeout 2\n' > "$DIR/t/sub/two.flow"; printf '# bad\nsim wait Nope --timeout 1\n' > "$DIR/t/bad.flow"
TO=$(cd "$DIR" && GITHUB_ACTIONS= "$OLDPWD/$CLI" test t --junit out/report.xml); TS=$?
check "jmux test runs every flow in a folder, in name order" "$(printf '%s' "$TO" | tr '\n' '~')|$TS" '^FAIL t/bad.flow~    ✗ 1 sim wait Nope --timeout 1~    after 1s, nothing called "Nope" (on screen: [^~]*)~    FAIL at step 1 of 1 (line 2) · screenshot: [^~]*png~PASS t/ok.flow (1 step, [0-9.]*s)~PASS t/sub/two.flow (1 step, [0-9.]*s)~FAIL 2/3 flows passed in [0-9.]*s|1$'
check "...and writes a JUnit report CI can read" "$(python3 -c 'import xml.etree.ElementTree as E,sys; s=E.parse(sys.argv[1]).getroot()[0]; f=[c for c in s if c.find("failure") is not None][0]; print(s.get("tests"), s.get("failures"), f.get("name"), f.find("failure").get("message")[:26])' "$DIR/out/report.xml")" '^3 1 t/bad.flow after 1s, nothing called "$'
check "on GitHub Actions a failure is an annotation on its line" "$(cd "$DIR" && GITHUB_ACTIONS=true "$OLDPWD/$CLI" test t/bad.flow | grep '^::error')" '^::error file=t/bad.flow,line=2,title=jmux flow failed::after 1s, nothing called "Nope"'
check "all passing exits 0" "$(cd "$DIR" && "$OLDPWD/$CLI" test t/ok.flow t/sub | tail -1)|$(cd "$DIR" && "$OLDPWD/$CLI" test t/ok.flow >/dev/null; echo $?)" '^PASS 2/2 flows in [0-9.]*s|0$'
check "no flows, or a path that isn't there, says so" "$(cd "$DIR" && "$OLDPWD/$CLI" test t0 2>&1)|$(cd "$DIR" && "$OLDPWD/$CLI" test t0 >/dev/null 2>&1; echo $?)|$(cd "$DIR" && "$OLDPWD/$CLI" test nope 2>&1)" "^error: no .flow files to run (looked in: t0)|2|error: no such file or folder: $DIR/nope$"
NP=$(pgrep -f "jmux.app/Contents/MacOS/jmux$" | wc -l | tr -d ' '); NT=$(ls -d "${TMPDIR:-/tmp}"/jmux-test.* 2>/dev/null | wc -l | tr -d ' ')
HO=$(cd "$DIR" && QA_STUBS="$DIR" JMUX_SOCKET="$DIR/nothing-here.sock" "$OLDPWD/$CLI" test t 2>&1); HS=$?
check "with no jmux running it starts a hidden one, and failure screenshots land in ./jmux-results" "$(printf '%s' "$HO" | head -1)|$(printf '%s' "$HO" | tail -1)|$HS|$(ls "$DIR/jmux-results" | grep -c 'bad-.*png')" '^started a hidden jmux for the flows|FAIL 2/3 flows passed in [0-9.]*s|1|1$'
sleep 1
check "...then quits it and leaves nothing behind" "$(pgrep -f "jmux.app/Contents/MacOS/jmux$" | wc -l | tr -d ' ')|$(ls -d "${TMPDIR:-/tmp}"/jmux-test.* 2>/dev/null | wc -l | tr -d ' ')" "^$NP|$NT$"

# 25.0: jmux run <file> picks its language's tool (extension, jmux.json, shebang) in a pane beside you; jmux repl keeps a REPL pane
RD="$DIR/runs"; mkdir -p "$RD"
printf 'import sys\nprint("hi from python", *sys.argv[1:])\n' > "$RD/hello.py"
printf '#include <stdio.h>\nint main(void) { puts("hi from c"); return 0; }\n' > "$RD/hello.c"
printf '#!/bin/sh\necho "shebang ok $1"\n' > "$RD/tool"; printf 'note one\n' > "$RD/notes.xyz"; printf 'let x: number = 1\n' > "$RD/a.ts"
printf '<h1>hi</h1>\n' > "$RD/page.html"; printf '# Notes\n' > "$RD/README.md"
$CLI new "$RD" "Runs" >/dev/null; sleep 1
rpane() { $CLI list --json | python3 -c "import json,sys; print(next((p['id'] for w in json.load(sys.stdin) for p in w['panes'] if p.get('name') == sys.argv[1]), ''))" "$1"; }
rcount() { $CLI list --json | python3 -c "import json,sys; print(sum(1 for w in json.load(sys.stdin) for p in w['panes'] if p.get('name') == sys.argv[1]))" "$1"; }
rwait() { i=0; until $CLI read "$1" 2>/dev/null | grep -q "$2" || [ $i -gt 60 ]; do sleep 0.25; i=$((i+1)); done; $CLI read "$1" | grep -c "$2"; }
check "jmux run hello.py runs it with python3 in a pane beside you, arguments and all" "$(cd "$RD" && "$OLDPWD/$CLI" run hello.py one "two words")|$(rwait "$(rpane '▶ hello.py')" 'hi from python one two words')" "^running python3 -u hello.py one 'two words'|1$"
check "...and running it again reuses that pane" "$(cd "$RD" && "$OLDPWD/$CLI" run hello.py again)|$(rcount '▶ hello.py')|$(rwait "$(rpane '▶ hello.py')" 'hi from python again')" '^running python3 -u hello.py again|1|1$'
check "a C file compiles to a scratch binary and runs" "$(cd "$RD" && "$OLDPWD/$CLI" run hello.c)|$(rwait "$(rpane '▶ hello.c')" '^hi from c')" '^running cc hello.c -o [^ ]*jmux-run/hello && [^ ]*jmux-run/hello|1$'
check "no extension: the shebang says what to run it with" "$(cd "$RD" && "$OLDPWD/$CLI" run tool x)|$(rwait "$(rpane '▶ tool')" 'shebang ok x')" '^running /bin/sh tool x|1$'
check "...runs stack in one column on the right, sharing its height" "$($CLI fractions)|$($CLI fractions column)" '^0.500,0.500|0.333,0.333,0.33[34]$'
check "a missing tool says which, and how to get it" "$(cd "$RD" && PATH=/usr/bin:/bin "$OLDPWD/$CLI" run a.ts 2>&1)|$(cd "$RD" && PATH=/usr/bin:/bin "$OLDPWD/$CLI" run a.ts >/dev/null 2>&1; echo $?)" '^error: TypeScript files need bun or deno or tsx or npx: brew install oven-sh/bun/bun|1$'
check "...and an unknown kind of file says how to teach it" "$(cd "$RD" && "$OLDPWD/$CLI" run notes.xyz 2>&1)" '^error: jmux doesn.t know how to run .xyz files: add a runner to jmux.json, like "runners": {".xyz": "tool $file"}$'
printf '{"runners": {".xyz": "cat $file"}}\n' > "$RD/jmux.json"
check "jmux.json runners teach it" "$(cd "$RD" && "$OLDPWD/$CLI" run notes.xyz)|$(rwait "$(rpane '▶ notes.xyz')" '^note one')" '^running cat notes.xyz|1$'
check "a page opens in a browser pane, Markdown in a preview" "$(cd "$RD" && "$OLDPWD/$CLI" run page.html)|$(cd "$RD" && "$OLDPWD/$CLI" run README.md)" '^opened page.html in a browser pane|previewing README.md$'
check "jmux repl py starts a Python REPL pane and types code into it" "$($CLI repl py 'print(6*7)')|$(rwait "$(rpane 'Python REPL')" '^42')" '^started Python REPL (\(ipython\|python3\))|1$'
check "...then reuses it" "$($CLI repl py 'print(7*7)')|$(rcount 'Python REPL')|$(rwait "$(rpane 'Python REPL')" '^49')" '^sent to Python REPL (\(ipython\|python3\))|1|1$'
check "a language without a REPL says which have one" "$($CLI repl cobol 2>&1)" '^error: no REPL for cobol (try: py, js'

# 26.0: web steps in flows: browser open, fill, click, press, wait and more replay like sim and mac steps; an agent's save as a flow
mkdir -p "$DIR/wf"; cp "$DIR/page.html" "$DIR/wf/page.html"
printf '# A web flow\nbrowser open page.html\nbrowser fill Email "flow@example.invalid"\nbrowser click "Press me"\nbrowser wait text "clicked flow@example.invalid" --timeout 3\nbrowser wait text "later text"\n' > "$DIR/wf/web.flow"
check "browser steps run in a flow: open a page next to it, fill, click, wait" "$($CLI flow run "$DIR/wf/web.flow" | tr '\n' '~')" '^✓ 1 browser open page.html~✓ 2 browser fill Email "flow@example.invalid"~✓ 3 browser click "Press me"~✓ 4 browser wait text "clicked flow@example.invalid" --timeout 3~✓ 5 browser wait text "later text"~PASS 5/5 steps in [0-9.]*s~$'
printf 'browser click "Press me"\nbrowser click "No such button"\n' > "$DIR/wf/bad.flow"
WO=$($CLI flow run "$DIR/wf/bad.flow"); WS=$?
check "a browser step that fails says why, with a picture of the page" "$(printf '%s' "$WO" | tr '\n' '~')|$WS|$(test -s "$(printf '%s' "$WO" | sed -n 's/.*screenshot: //p')" && echo png)" '^✓ 1 browser click "Press me"~✗ 2 browser click "No such button"~    nothing matches No such button~FAIL at step 2 of 2 (line 2) · screenshot: .*|1|png$'
AP=$(rpane '▶ tool')
JMUX_PANE_ID=$AP $CLI browser fill Email 'agent@example.invalid' >/dev/null; JMUX_PANE_ID=$AP $CLI browser click 'Press me' >/dev/null
JMUX_PANE_ID=$AP $CLI browser eval '1 + 1' >/dev/null; JMUX_PANE_ID=$AP $CLI browser click 'not on this page' >/dev/null
JMUX_PANE_ID=$AP $CLI browser wait text 'clicked agent' --timeout 2 >/dev/null; JMUX_PANE_ID=$AP $CLI browser press Tab >/dev/null
check "an agent's browser steps are flow steps (not its reads or its misses)" "$(JMUX_PANE_ID=$AP $CLI flow steps | tr '\n' '~')" '^browser fill Email agent@example.invalid~browser click "Press me"~browser wait text "clicked agent" --timeout 2~browser press Tab~$'
check "...that save and run back" "$(JMUX_PANE_ID=$AP $CLI flow save "$DIR/wf/agent.flow")|$($CLI flow run "$DIR/wf/agent.flow" | tail -1)" "^saved 4 steps to $DIR/wf/agent.flow|PASS 4/4 steps in"
printf 'browser fly away\n' > "$DIR/wf/p1.flow"; printf 'browser fill Email\n' > "$DIR/wf/p2.flow"; printf 'browser wait soon x\n' > "$DIR/wf/p3.flow"
check "a browser step that doesn't parse says what it takes" "$($CLI flow run "$DIR/wf/p1.flow")|$($CLI flow run "$DIR/wf/p2.flow")|$($CLI flow run "$DIR/wf/p3.flow")" '^error: line 1: browser fly isn.t a flow step (steps: open, click, fill, press, wait, expect, eval, back, forward, reload, screenshot)|error: line 1: browser fill <target> <value>|error: line 1: browser wait text|selector <what> \[--timeout N\]$'
WT=$(cd "$DIR/wf" && GITHUB_ACTIONS= JMUX_SOCKET="$DIR/nothing-here.sock" "$OLDPWD/$CLI" test web.flow 2>&1); WTS=$?
check "jmux test runs web flows in a hidden jmux too: no simulator needed" "$(printf '%s' "$WT" | tr '\n' '~')|$WTS" '^started a hidden jmux for the flows~PASS web.flow (5 steps, [0-9.]*s)~PASS 1/1 flow in [0-9.]*s|0$'

# 27.0: the flow language: set and ${NAME} (else the environment), Keychain secrets kept out of the output, include, repeat, expect
cat > "$DIR/security" <<'SEC'
#!/bin/sh
Q=${QA_STUBS:-$JMUX_QA_DIR}
[ "$1 $2" = "find-generic-password -s" ] && [ "$4" = -w ] || exit 2
[ -f "$Q/keychain/$3" ] || { echo "security: SecKeychainSearchCopyNext: The specified item could not be found in the keychain." >&2; exit 44; }
cat "$Q/keychain/$3"
SEC
chmod +x "$DIR/security"; mkdir -p "$DIR/keychain" "$DIR/lf"; printf 's3cret pass\n' > "$DIR/keychain/larder-test"; cp "$DIR/page.html" "$DIR/lf/"
printf '# Sign in\nbrowser fill Email ${EMAIL}\nbrowser click "Press me"\n' > "$DIR/lf/login.flow"
printf 'set EMAIL "${QA_USER}@example.invalid"\nbrowser open page.html\ninclude login.flow\nbrowser expect text "clicked ${QA_USER}@example.invalid"\nbrowser expect value Email "${QA_USER}@example.invalid"\nrepeat 2\n  browser click "Press me"\nend\nbrowser expect count "#email" 1\n' > "$DIR/lf/main.flow"
check "set, \${NAME} from the shell, include, repeat and expect" "$(QA_USER=ada $CLI flow run "$DIR/lf/main.flow" | tr '\n' '~')" '^✓ 1 browser open page.html~✓ 2 browser fill Email ${EMAIL}~✓ 3 browser click "Press me"~✓ 4 browser expect text "clicked ${QA_USER}@example.invalid"~✓ 5 browser expect value Email "${QA_USER}@example.invalid"~✓ 6 browser click "Press me"~✓ 7 browser click "Press me"~✓ 8 browser expect count "#email" 1~PASS 8/8 steps in'
printf 'secret PW larder-test\nbrowser fill Email ${PW}\nbrowser expect value Email nope\n' > "$DIR/lf/secret.flow"
SO=$($CLI flow run "$DIR/lf/secret.flow")
check "a secret comes from the Keychain and never shows, even when a check fails on it" "$(printf '%s' "$SO" | tr '\n' '~' | sed 's/ · screenshot.*//')|$(printf '%s' "$SO" | grep -c s3cret)|$($CLI browser eval "document.getElementById('email').value")" '^✓ 1 browser fill Email ${PW}~✗ 2 browser expect value Email nope~    expected Email to be "nope", it.s "••••"~FAIL at step 2 of 2 (line 3)|0|s3cret pass$'
printf 'browser fill Email ${NOPE_X}\n' > "$DIR/lf/e1.flow"; printf '\nsecret X nope-item\n' > "$DIR/lf/e2.flow"; printf 'repeat 3\nbrowser reload\n' > "$DIR/lf/e3.flow"
printf 'include gone.flow\n' > "$DIR/lf/e4.flow"; printf 'browser reload\nbrowser fill Email ${NOPE_Y}\n' > "$DIR/lf/inner.flow"; printf '# outer\ninclude inner.flow\n' > "$DIR/lf/e5.flow"
check "what's wrong, and where: unset, no Keychain item, no end, no file, inside an include" "$(for e in 1 2 3 4 5; do $CLI flow run "$DIR/lf/e$e.flow"; done | tr '\n' '~')" '^error: line 1: ${NOPE_X} isn.t set (set NOPE_X <value> in the flow, or export NOPE_X)~error: line 2: no Keychain item called nope-item (add it: security add-generic-password -s nope-item -a $USER -w)~error: line 1: repeat without an end~error: line 1: no flow at gone.flow~error: line 2: inner.flow line 2: ${NOPE_Y} isn.t set'
check "browser expect works from the command line too, and exits 1 when it doesn't hold" "$({ $CLI browser expect count '#email' 1; $CLI browser expect count '#email' 3; echo "rc=$?"; } | tr '\n' '~')" '^ok~error: expected 3 matching #email, there is 1~rc=1~$'
AQ=$(rpane '▶ hello.c')
JMUX_PANE_ID=$AQ $CLI browser expect text clicked >/dev/null; JMUX_PANE_ID=$AQ $CLI browser expect value Email 'not it' >/dev/null
check "an agent's checks save into its flow too" "$(JMUX_PANE_ID=$AQ $CLI flow steps | tr '\n' '~')" '^browser expect text clicked~$'

# 28.0: flow repair: a missed label names the closest one there; jmux flow fix rewrites the line and runs it again
mkdir -p "$DIR/ff"; cp "$DIR/page.html" "$DIR/ff/"
printf 'browser open page.html\nbrowser click "Press it"\n' > "$DIR/ff/miss.flow"
check "a missed label names the closest one on the page, and how to fix the flow" "$($CLI flow run "$DIR/ff/miss.flow" | tr '\n' '~' | sed 's/ · screenshot.*//')" '^✓ 1 browser open page.html~✗ 2 browser click "Press it"~    nothing matches Press it; did you mean "Press me"?~    jmux flow fix miss.flow puts that in the flow~FAIL at step 2 of 2 (line 2)$'
printf '# Press it\nbrowser open page.html\n  browser click "Press it"\nbrowser expect text clicked\n' > "$DIR/ff/fix.flow"
check "jmux flow fix rewrites the line and runs the flow again" "$($CLI flow fix "$DIR/ff/fix.flow" | tr '\n' '~')|$(sed -n 3p "$DIR/ff/fix.flow")|$($CLI flow fix "$DIR/ff/fix.flow" >/dev/null; echo $?)" '^line 3: browser click "Press it" → browser click "Press me"~✓ 1 browser open page.html~✓ 2 browser click "Press me"~✓ 3 browser expect text clicked~PASS 3/3 steps in [0-9.]*s~|  browser click "Press me"|0$'
printf 'browser click Zebra\n' > "$DIR/ff/far.flow"; printf 'set B "Press it"\nbrowser click ${B}\n' > "$DIR/ff/var.flow"
check "...and leaves alone what it can't be sure of" "$($CLI flow fix "$DIR/ff/far.flow" | head -3 | tr '\n' '~')$($CLI flow fix "$DIR/ff/far.flow" >/dev/null; echo $?)|$($CLI flow fix "$DIR/ff/var.flow" | sed -n 2p)" '^nothing to fix~✗ 1 browser click Zebra~    nothing matches Zebra~1|can.t fix line 2 by itself (it uses ${…} or an included flow): "Press it" is now "Press me"$'

# 29.0: the device matrix: jmux test on several devices, light and dark, at large text, then a contact sheet of the screens
check "sim textsize sets the device's text size, and says what it is" "$($CLI sim textsize huge)|$($CLI sim textsize)|$($CLI sim textsize default >/dev/null; $CLI sim textsize)|$($CLI sim textsize tiny)" '^ok|accessibility-extra-extra-extra-large|large|error: sim textsize default|large|huge (or a size like accessibility-large)$'
uij '' ''; XL=$(wc -l < "$DIR/xcrun.log")
MO=$(cd "$DIR" && GITHUB_ACTIONS= "$OLDPWD/$CLI" test t/ok.flow t/sub/two.flow --devices "iPhone 15, iPad" --appearance light,dark --text large --junit mx/report.xml --out mx); MS=$?
check "jmux test --devices --appearance --text runs every flow on every setup" "$(printf '%s' "$MO" | tr '\n' '~' | sed 's/([0-9]* steps\{0,1\}, [0-9.]*s)//g')|$MS" '^== iPhone 15 · light · large text~PASS t/ok.flow ~PASS t/sub/two.flow ~== iPhone 15 · dark · large text~PASS t/ok.flow ~PASS t/sub/two.flow ~== iPad Air (5th generation) · light · large text~PASS t/ok.flow ~PASS t/sub/two.flow ~== iPad Air (5th generation) · dark · large text~PASS t/ok.flow ~PASS t/sub/two.flow ~contact sheet: '"$DIR"'/mx/sheet.png~PASS 8/8 runs: 2 flows on 4 setups in [0-9]*s|0$'
check "...switching only what differs on each device as it goes" "$(tail -n +$((XL + 1)) "$DIR/xcrun.log" | grep -o 'ui [A-Z0-9-]* \(appearance\|content_size\) [a-z-]*' | sed 's/^ui \(.\)[A-Z0-9-]*/ui \1/' | tr '\n' ',')" '^ui A appearance light,ui A content_size extra-extra-extra-large,ui A appearance dark,ui C appearance light,ui C appearance dark,$'
check "...with one JUnit report, a suite per setup, and a screen per run" "$(python3 -c 'import xml.etree.ElementTree as E,sys; r=E.parse(sys.argv[1]).getroot(); print(len(r), sum(len(s) for s in r), r[1].get("name"), r[1][0].get("name"))' "$DIR/mx/report.xml")|$(ls "$DIR"/mx/screens/*/*.png | wc -l | tr -d ' ')|$(sips -g pixelWidth "$DIR/mx/sheet.png" 2>/dev/null | tail -1 | tr -d ' ')" '^4 8 jmux flows · iPhone 15 · dark · large text t/ok.flow · iPhone 15 · dark · large text|8|pixelWidth:[0-9]*$'
BO=$(cd "$DIR" && GITHUB_ACTIONS= "$OLDPWD/$CLI" test t/bad.flow --devices "iPhone 15" --appearance light,dark --out mx2); BS=$?
check "a failure on any setup fails the run, and the sheet marks it" "$(printf '%s' "$BO" | grep -c '^FAIL t/bad.flow$')|$(printf '%s' "$BO" | tail -1 | sed 's/ in [0-9]*s$//')|$BS|$(test -s "$DIR/mx2/sheet.png" && echo sheet)" '^2|FAIL 0/2 runs passed: 1 flow on 2 setups|1|sheet$'
printf 'browser reload\n' > "$DIR/t0/web.flow"
check "...and the matrix is only for flows with sim steps" "$( { cd "$DIR" && "$OLDPWD/$CLI" test t0/web.flow --devices "iPhone 15" 2>&1; echo "rc=$?"; } | tr '\n' '~')" '^error: --devices, --appearance and --text are for flows with sim steps~rc=2~$'

# 30.0: accessibility audit: unlabeled controls, tap targets under 44 points and low-contrast text, from the tree and a screenshot
uij '{"role":"Button","label":"","value":"","id":"","frame":[340,60,30,30],"depth":1},{"role":"Button","label":"Later","value":"","id":"","frame":[24,200,80,30],"depth":1},{"role":"StaticText","label":"Faint note","value":"","id":"","frame":[24,400,200,20],"depth":1},' ''
mkpng "$DIR/frame.png" 393 852 30,405,120,415
AO=$($CLI sim audit 2>&1); AS=$?
check "sim audit finds unlabeled controls, small tap targets and low-contrast text" "$(printf '%s' "$AO" | tr '\n' '~')|$AS" '^4 issues on this screen (1 unlabeled, 2 small, 1 low contrast):~  Button at 355,75 has no label: VoiceOver can.t say what it is~  Button at 355,75 is 30x30 points, under 44x44~  Button "Later" is 80x30 points, under 44x44~  StaticText "Faint note" has contrast 3.9:1, under 4.5:1|1$'
printf '# Sign-in screen\nsim wait Email\nsim audit\n' > "$DIR/qaflows/audit.flow"
check "...and it's a flow step that fails the flow" "$($CLI flow run "$DIR/qaflows/audit.flow" | head -3 | tr '\n' '~')" '^✓ 1 sim wait Email~✗ 2 sim audit~    4 issues on this screen (1 unlabeled, 2 small, 1 low contrast):~$'
uij '' ''; mkpng "$DIR/frame.png" 393 852
check "a screen with none says what it checked" "$($CLI sim audit; echo "rc=$?")" '^no issues on this screen (4 elements checked)$'
uij '{"role":"Button","label":"Go","value":"","id":"","frame":[24,100,345,44],"depth":1},{"role":"Button","label":"Done","value":"","id":"","frame":[24,160,60,30],"depth":1,"enabled":false},{"role":"Cell","label":"","value":"","id":"","frame":[0,200,393,50],"depth":1},{"role":"StaticText","label":"Wi-Fi","value":"","id":"","frame":[16,215,60,20],"depth":2},{"role":"TextField","label":"","value":"a@b.co","id":"mail","frame":[24,260,345,44],"depth":1},' ''
mkpng "$DIR/frame.png" 393 852 150,115,250,129
AO=$($CLI sim audit 2>&1); AS=$?
check "...small text on a 44-point button needs 4.5:1, a filled field still needs a label, and disabled controls and rows named by their text pass" "$(printf '%s' "$AO" | tr '\n' '~')|$AS" '^2 issues on this screen (1 unlabeled, 1 low contrast):~  TextField at 197,282 has no label: VoiceOver can.t say what it is~  Button "Go" has contrast 3.9:1, under 4.5:1|1$'
uij '' ''; printf 'not a png' > "$DIR/frame.png"
check "...and with no screenshot it says contrast wasn't checked, rather than passing" "$($CLI sim audit 2>&1 | cut -c1-55; echo "rc=$?")" "^couldn.t take a screenshot, so contrast wasn.t checked"
cp site/img/iphone-home.png "$DIR/frame.png"

# 31.0: App Store screenshots: each flow's last screen per device, clean status bar, raw at the device's size and framed with a caption, uploaded with asc
uij '' ''; cp site/img/iphone-home.png "$DIR/frame.png"
printf '# Pair your Mac in a minute\nsim wait Email\n' > "$DIR/t/store.flow"
printf '#!/bin/sh\necho "$*" >> "%s/asc.log"\n' "$DIR" > "$DIR/asc"; chmod +x "$DIR/asc"
XL=$(wc -l < "$DIR/xcrun.log")
SO=$(cd "$DIR" && GITHUB_ACTIONS= JMUX_ASC="$DIR/asc" "$OLDPWD/$CLI" shots t/store.flow --devices "iPhone 15" --out st --upload --app 123 --version 2.0); SS=$?
check "jmux shots saves each flow's last screen per device, raw and framed with its first comment as the caption" "$(printf '%s' "$SO" | grep -c '^store screenshots: 1 in ')|$SS|$(ls "$DIR/st/iphone-15-light" "$DIR/st/iphone-15-light/framed" 2>/dev/null | grep -c png)|$(sips -g pixelWidth -g pixelHeight "$DIR/st/iphone-15-light/framed/01-store.png" | awk '/pixel/ {print $2}' | tr '\n' 'x')" '^1|0|2|1179x2556x$'
check "...with a clean status bar, and the framed copy isn't the raw one" "$(tail -n +$((XL + 1)) "$DIR/xcrun.log" | grep -c 'status_bar .* override --time 9:41')|$(cmp -s "$DIR/st/iphone-15-light/01-store.png" "$DIR/st/iphone-15-light/framed/01-store.png" || echo differs)" '^[1-9][0-9]*|differs$'
check "...and --upload sends each device's framed shots with asc, by App Store size" "$(cat "$DIR/asc.log")" "^screenshots upload --app 123 --version 2.0 --path $DIR/st/iphone-15-light/framed --device-type IPHONE_61\$"
check "...--upload needs the app and version" "$( { cd "$DIR" && "$OLDPWD/$CLI" shots t/store.flow --upload 2>&1; echo "rc=$?"; } | tr '\n' '~')" '^error: --upload needs --app and --version~rc=2~$'

# 32.0: logs and crashes: a pane with the apps' log, crash reports read with where they happened, and a failing flow step that names its crash
SA=AAAAAAAA-0000-4000-8000-000000000001
check "sim crashes with none says so" "$($CLI sim crashes)" '^no app crashes on this simulator in the last 60 minutes$'
ips() { printf '{"app_name":"Demo","bundleID":"com.example.demo"}\n{"procPath":"/Users/x/Library/Developer/CoreSimulator/Devices/%s/data/Containers/Bundle/Application/1/Demo.app/Demo","exception":{"type":"EXC_BREAKPOINT","signal":"SIGTRAP"},"asi":{"libswiftCore.dylib":["Demo/ViewController.swift:42: Fatal error: Unexpectedly found nil"]},"faultingThread":0,"usedImages":[{"path":"/usr/lib/libswiftCore.dylib"},{"path":"/Users/x/Library/Developer/CoreSimulator/Devices/%s/data/Containers/Bundle/Application/1/Demo.app/Demo"}],"threads":[{"triggered":true,"frames":[{"imageIndex":0,"symbol":"_assertionFailure"},{"imageIndex":1,"symbol":"ViewController.tap(_:)","sourceFile":"ViewController.swift","sourceLine":42}]}]}\n' "$2" "$2" > "$DIR/crashes/$1.ips"; }
ips demo-1 "$SA"; ips other-1 BBBBBBBB-0000-4000-8000-000000000002
check "...and lists this simulator's crashes with the function, file and line, and Swift's message" "$($CLI sim crashes | head -1 | cut -c11-)" '^Demo crashed: EXC_BREAKPOINT (SIGTRAP) in ViewController.tap(_:) at ViewController.swift:42 · Demo/ViewController.swift:42: Fatal error: Unexpectedly found nil$'
check "...only this simulator's" "$($CLI sim crashes | grep -c crashed)" '^1$'
printf 'sim wait Nope --timeout 1\n' > "$DIR/qaflows/crash.flow"; ips demo-2 "$SA"
check "a flow step that fails after the app crashed says where it crashed" "$($CLI flow run "$DIR/qaflows/crash.flow" | sed -n 3,4p | tr '\n' '~')" "^    the app crashed during the flow: Demo crashed: EXC_BREAKPOINT (SIGTRAP) in ViewController.tap(_:) at ViewController.swift:42 · .*~    report: $DIR/crashes/demo-[12].ips~\$"
rm -f "$DIR/crashes/"*.ips
LO=$($CLI sim log Demo); LP=$(printf '%s' "$LO" | awk '{print $NF}'); sleep 4
LT=$($CLI read "$LP" | tr -cd '\11\40-\176')   # the pane's text, wrapped lines joined
check "sim log streams the apps' log in a pane of its own" "$LO|$(printf '%s' "$LT" | grep -c "simctl spawn $SA log stream --style compact --level debug --predicate 'processImagePath CONTAINS \"/Containers/Bundle/Application/\" AND process == \"Demo\"'.*UIKitApplication:com.example.demo")" '^streaming the log in pane [0-9A-F-]*|1$'

# 33.0: network: an HTTP server the simulator's app talks to, its requests in a pane, mocked routes from files, the rest to an upstream
NO=$($CLI sim net --port 0); U=$(printf '%s' "$NO" | grep -o 'http://127.0.0.1:[0-9]*' | head -1); NP=$(printf '%s' "$NO" | awk '{print $NF}')
check "sim net listens on this Mac's localhost and shows requests in a pane" "$NO" '^listening on http://127.0.0.1:[0-9]*: mocked routes answer from their file. Apps started with jmux sim run get it as JMUX_API. Requests show in pane [0-9A-F-]*$'
check "...a route with no mock and no upstream is a 404 that says so" "$(curl -s -m 5 -w ' %{http_code}' "$U/nope?x=1" | tr '\n' '~')" '^jmux: no mock for GET /nope~ 404$'
printf '{"name":"Ada"}' > "$DIR/user.json"
check "sim mock answers a route from a file, as JSON" "$($CLI sim mock GET /api/user "$DIR/user.json")|$(curl -s -m 5 -w ' %{http_code} %{content_type}' "$U/api/user")" "^GET /api/user answers 200 from user.json on $U|{\"name\":\"Ada\"} 200 application/json\$"
check "...or from JSON in quotes, with a status, for any method" "$(cd "$DIR" && "$JC" sim mock POST /api/login '{"ok":false}' 401 >/dev/null; curl -s -m 5 -X POST -d 'a=1' -w ' %{http_code}' "$U/api/login")" '^{"ok":false} 401$'
check "...and a path ending in * covers everything under it" "$($CLI sim mock GET '/img/*' "$DIR/frame.png" >/dev/null; curl -s -m 5 -o /dev/null -w '%{http_code} %{content_type}' "$U/img/a/b.png")|$($CLI sim mock list | wc -l | tr -d ' ')" '^200 image/png|3$'
check "...and a bad method or a missing file is an error" "$($CLI sim mock FETCH /x '{}')|$($CLI sim mock GET /x "$DIR/nofile.json")" "^error: FETCH isn't an HTTP method (GET, POST, PUT, PATCH, DELETE or \* for any)|error: no file at $DIR/nofile.json (or give the JSON itself, in quotes)\$"
mkdir -p "$DIR/up"; printf 'hi from upstream' > "$DIR/up/hello.txt"; UP=$((20000 + $$ % 20000))
python3 -m http.server "$UP" --bind 127.0.0.1 --directory "$DIR/up" >/dev/null 2>&1 & UPID=$!; sleep 1.5
check "sim net --upstream sends routes with no mock on to the real API" "$($CLI sim net --upstream "http://127.0.0.1:$UP" --port 0 | grep -c "the rest go to http://127.0.0.1:$UP")|$(curl -s -m 5 -w ' %{http_code}' "$U/hello.txt")|$(curl -s -m 5 "$U/api/user")" '^1|hi from upstream 200|{"name":"Ada"}$'
kill $UPID 2>/dev/null
printf '# a flow with a mock\nmock GET /api/flow flow.json 201\n' > "$DIR/qaflows/net.flow"; printf '{"from":"flow"}' > "$DIR/qaflows/flow.json"
check "a flow's mock step sets up a route from a file next to the flow" "$($CLI flow run "$DIR/qaflows/net.flow" | tail -1 | sed 's/ in [0-9.]*s$//')|$(curl -s -m 5 -w ' %{http_code}' "$U/api/flow")" '^PASS 1/1 steps|{"from":"flow"} 201$'
sleep 1
check "...and every request is in the log the pane shows, with how it was answered" "$(sed 's/^[0-9:]*  //; s/  [0-9]*ms$//' "$DIR/net.log" | tr '\n' '~')" "^GET /nope?x=1  404  no mock~GET /api/user  200  mock user.json~POST /api/login  401  mock~GET /img/a/b.png  200  mock frame.png~GET /hello.txt  200  → 127.0.0.1~GET /api/user  200  mock user.json~GET /api/flow  201  mock flow.json~\$"
check "...as it happens" "$($CLI read "$NP" | tr -cd '\11\12\40-\176' | grep -c 'GET /api/flow  201  mock flow.json')" '^1$'
rm -f "$DIR/Demo/BROKEN"   # 18.0 left it failing to build
SR=$(cd "$DIR/Demo" && JMUX_SIM_SETTLE=0 "$JC" sim run)
check "sim run hands the app the server's address as JMUX_API" "$(grep -c "^launch env JMUX_API=$U\$" "$DIR/xcrun.log")" '^[1-9]'
NB=$(grep -c "^launch env JMUX_API=" "$DIR/xcrun.log"); RL=$($CLI sim relaunch)
check "...and keeps it when jmux restarts the app (relaunch, flow gen, perf)" "$RL|$(( $(grep -c "^launch env JMUX_API=$U\$" "$DIR/xcrun.log") - NB ))" '^ok [a-z.]*|1$'
check "sim net stop closes it and forgets the mocks" "$($CLI sim net stop)|$(curl -s -m 5 -o /dev/null -w '%{http_code}' "$U/api/user")|$($CLI sim mock list)" '^ok|000|no mocks$'

# 34.0: performance: time to the first screen and memory, with budgets that fail a flow
uij '{"role":"Button","label":"Go","value":"","id":"","frame":[24,100,345,44],"depth":1},' ''
check "sim perf memory reads the app's memory" "$($CLI sim perf memory)" '^memory 150 MB (com.example.demo)$'
check "...and a budget it's over fails" "$( { $CLI sim perf memory --budget 100MB; echo "rc=$?"; } | tr '\n' '~')" '^error: memory 150 MB, over the 100 MB budget (com.example.demo)~rc=1~$'
XL=$(wc -l < "$DIR/xcrun.log")
check "sim perf launch times the first screen, the median of a few runs" "$($CLI sim perf launch --runs 2 --budget 5s)|$(tail -n +$((XL + 1)) "$DIR/xcrun.log" | grep -c "^simctl launch --terminate-running-process [A-F0-9-]* com.example.demo$")" '^launch [0-9.]*s (median of 2: [0-9.]*s, [0-9.]*s), under the 5s budget (com.example.demo)|2$'
check "...and both with no argument" "$($CLI sim perf --runs 1 | tr '\n' '~')" '^launch [0-9.]*s (com.example.demo)~memory 150 MB (com.example.demo)~$'
check "...a bad budget, a budget with nothing to measure, or an app that isn't running is an error" "$($CLI sim perf memory --budget fast)|$($CLI sim perf --budget 2s 2>&1)|$($CLI sim perf memory --app com.nope)" '^error: fast isn.t a memory budget (like 300MB or 1GB)|error: --budget goes with launch or memory|error: com.nope isn.t running, so there.s no memory to measure$'
uij '{"role":"Button","label":"Go","value":"","id":"","frame":[24,100,345,44],"depth":1},' ''
printf '# budgets\nperf launch < 5s\nperf memory < 200MB\n' > "$DIR/qaflows/perf.flow"
check "a flow's perf steps pass under budget" "$($CLI flow run "$DIR/qaflows/perf.flow" | tail -1 | sed 's/ in [0-9.]*s$//')" '^PASS 2/2 steps$'
printf 'perf memory < 100MB\n' > "$DIR/qaflows/perf2.flow"
check "...and fail the flow over it, saying by how much" "$($CLI flow run "$DIR/qaflows/perf2.flow" | sed -n 1,2p | tr '\n' '~')" '^✗ 1 perf memory < 100MB~    memory 150 MB, over the 100 MB budget (com.example.demo)~$'

# 35.0: flow gen: explore the app by the names on screen and save a flow that gets there, and passes
mkdir -p "$DIR/nav"
scr() { printf '[{"role":"Application","label":"Demo","value":"","id":"","frame":[0,0,393,852],"depth":0},%s]' "$2" > "$DIR/nav/$1.json"; }
el() { printf '{"role":"%s","label":"%s","value":"","id":"","frame":[24,%s,345,44],"depth":1}' "$1" "$2" "$3"; }
scr HOME "$(el StaticText Welcome 100),$(el Button 'Log in' 600),$(el Button 'Get started' 680)"
scr 'Get started' "$(el StaticText 'Create your account' 100),$(el TextField Email 200),$(el SecureTextField Password 260),$(el Button 'Create account' 680)"
scr 'Create account' "$(el StaticText Home 100),$(el Button 'Delete account' 600),$(el Button Settings 680)"
scr Settings "$(el StaticText Settings 100),$(el StaticText Notifications 200)"
scr 'Log in' "$(el StaticText 'Log in' 100),$(el Button Back 680)"
cp "$DIR/nav/HOME.json" "$DIR/ui.json"
GO=$(cd "$DIR" && "$JC" flow gen "sign up and open settings"); GS=$?
check "flow gen finds the way by name, filling fields on the way, and saves it" "$(printf '%s' "$GO" | tr '\n' '~')|$GS" "^# sign up and open settings~sim tap \"Get started\"~sim fill Email test@example.com~sim fill Password \"Passw0rd!\"~sim tap \"Create account\"~sim tap Settings~sim wait Notifications~saved $DIR/flows/sign-up-and-open-settings.flow, and it passes|0\$"
cp "$DIR/nav/HOME.json" "$DIR/ui.json"
check "...the file is that flow, and it replays" "$(head -1 "$DIR/flows/sign-up-and-open-settings.flow")|$($CLI flow run "$DIR/flows/sign-up-and-open-settings.flow" | tail -1 | sed 's/ in [0-9.]*s$//')" '^# sign up and open settings|PASS 6/6 steps$'
check "...and won't write over a flow that's there" "$(cd "$DIR" && "$JC" flow gen "sign up"  --out flows/sign-up-and-open-settings.flow; echo "rc=$?")" 'flows/sign-up-and-open-settings.flow is already there'
check "...and never taps what loses work" "$(grep -c 'Delete' "$DIR/flows/sign-up-and-open-settings.flow")" '^0$'
check "a goal it can't reach says so, with what it found" "$(cd "$DIR" && "$JC" flow gen "open billing" --out nope.flow; echo "rc=$?")" '^error: couldn.t find "billing" within three taps (tried [0-9]* paths). Steps so far:'
rm -rf "$DIR/nav"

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

grep -i "error\|exception\|ambiguous" "$DIR/log" | head -3
echo "shots: $SHOTS"
[ $fails -eq 0 ] && echo "ALL PASS" || { echo "$fails FAILED"; exit 1; }
