# Agents: the phone link, events, broadcast, themes, the plan meter, the vault and tasks.
# Run by qa.sh, which sources qa/setup.sh and starts a fresh jmux first.

$CLI send 'cd /tmp && clear\n' >/dev/null; sleep 1.5; mkdir -p "$DIR/cfg/jmux"

# jmux on iPhone: the remote link (8.1)
PROBE=build/remote-probe
[ "$PROBE" -nt ios/Shared/RemoteClient.swift ] && [ "$PROBE" -nt ios/Shared/Alert.swift ] && [ "$PROBE" -nt ios/Probe/main.swift ] ||
  swiftc -O ios/Shared/RemoteClient.swift ios/Shared/Alert.swift ios/Probe/main.swift -o "$PROBE" 2>/dev/null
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

# Alerts on the phone (46): sealed here, carried by a relay (a stand-in, which keeps what it was sent), opened there.
cat > "$DIR/relay.py" <<'PY'
import http.server, socketserver, sys
class H(http.server.BaseHTTPRequestHandler):
    def do_POST(self):
        b = self.rfile.read(int(self.headers["Content-Length"])).decode()
        open(sys.argv[2], "a").write(b + "\n")
        self.send_response(410 if "dead" in b else 200); self.send_header("Content-Length", "0"); self.end_headers()
    def log_message(self, *a): pass
socketserver.TCPServer.allow_reuse_address = True
socketserver.TCPServer(("127.0.0.1", int(sys.argv[1])), H).serve_forever()  # HTTPServer looks its own name up first, which can take seconds
PY
APORT=$((RPORT + 1)); ALOG="$DIR/relay.log"; : > "$ALOG"
python3 "$DIR/relay.py" $APORT "$ALOG" & RELAY=$!
answers $APORT
printf 'remote = true\nremote-port = %s\nphone-alert-after = 1\nphone-alert-relay = http://127.0.0.1:%s/push\n' "$RPORT" "$APORT" > "$DIR/cfg/jmux/config"
TOK=$(printf 'ab%.0s' $(seq 32)); DEAD=$(printf 'dead%.0s' $(seq 16))
sent() { wc -l < "$ALOG" | tr -d ' '; }
sealed() { tail -1 "$ALOG" | python3 -c 'import json, sys; print(json.load(sys.stdin)["data"])'; }
$CLI agent blocked "$PHP" >/dev/null; sleep 2
check "no phone asked for alerts: nothing is sent" "$(sent)" "^0$"
check "a phone with a bad token is turned down" "$($PROBE "$RL" alerts-on '../x' production)" "^error: bad token"
check "a phone turns alerts on over the link" "$($PROBE "$RL" alerts-on "$TOK" development)" "^ok$"
check "...and is kept in a file only you can read" "$(stat -f %Lp "$DIR/phones.json")" "^600$"
$CLI agent working "$PHP" >/dev/null; $CLI agent blocked "$PHP" >/dev/null; JMUX_PANE_ID=$PHP $CLI notify "Claude Code" "Run ./secret-deploy.sh?" >/dev/null
i=0; until [ "$(sent)" != 0 ] || [ $i -gt 60 ]; do sleep 0.25; i=$((i+1)); done; sleep 1.5
check "a blocked agent alerts the phone, once" "$(sent)" "^1$"
check "...without the relay seeing the question" "$(grep -c 'secret-deploy\|phone"' "$ALOG")" "^0$"
A1=$($PROBE "$RL" open-alert "$(sealed)")
check "...which the phone opens with its code" "$(printf '%s\n' "$A1" | sed -n 1,3p | tr '\n' '|')" "^phone|Run ./secret-deploy.sh?|$PHP|$"
check "...and another phone can't" "$($PROBE "$BADL" open-alert "$(sealed)")" "^sealed$"
ASK1=$(printf '%s\n' "$A1" | sed -n 5p)
$CLI agent blocked "$PHP" >/dev/null; JMUX_PANE_ID=$PHP $CLI notify "Claude Code" "Delete the database?" >/dev/null
i=0; until [ "$(sent)" -gt 1 ] || [ $i -gt 60 ]; do sleep 0.25; i=$((i+1)); done
check "a late Allow never answers a newer question" "$($PROBE "$RL" decide allow "$PHP" "" "$ASK1")|$($CLI agent "" "$PHP")" "^error: already answered|blocked$"
ASK2=$($PROBE "$RL" open-alert "$(sealed)" | sed -n 5p)
check "...and the right one goes through" "$($PROBE "$RL" decide allow "$PHP" "" "$ASK2")|$($CLI agent "" "$PHP")" "^ok|working$"
# A reply to Claude's permission menu: Escape, then the words, then Return (the menu ignores words typed straight at it).
$CLI send '\003' "$PHP" >/dev/null; sleep 0.3  # the 1 that Allow typed
JMUX_PANE_ID=$PHP $CLI resume "claude --resume qa" >/dev/null; $CLI send 'cat -v\n' "$PHP" >/dev/null; sleep 0.8; $CLI agent blocked "$PHP" >/dev/null
check "a reply with nothing in it isn't sent" "$($PROBE "$RL" decide reply "$PHP" "  ")|$($CLI agent "" "$PHP")" "^error: nothing to send|blocked$"
$PROBE "$RL" decide reply "$PHP" "use staging" >/dev/null; sleep 1.6
check "a reply to Claude says no to the menu, then types it" "$($CLI read "$PHP" --lines 6)" '^^\[use staging'
$CLI send '\003' "$PHP" >/dev/null; JMUX_PANE_ID=$PHP $CLI resume "" >/dev/null; sleep 0.4
N=$(sent); $CLI agent blocked "$PHP" >/dev/null; $CLI agent working "$PHP" >/dev/null; sleep 2
check "answered at the Mac first: the phone stays quiet" "$(sent)" "^$N$"
$PROBE "$RL" alerts-off "$TOK" >/dev/null; $PROBE "$RL" alerts-on "$DEAD" production >/dev/null
$CLI agent blocked "$PHP" >/dev/null; i=0; while [ -e "$DIR/phones.json" ] && [ $i -lt 60 ]; do sleep 0.25; i=$((i+1)); done; $CLI agent working "$PHP" >/dev/null
check "a phone Apple no longer knows is forgotten" "$(tail -1 "$ALOG" | grep -c dead)|$(test -e "$DIR/phones.json" && echo kept || echo gone)" "^1|gone$"
$PROBE "$RL" alerts-on "$TOK" development >/dev/null
OLDL=$RL; $CLI remote new-key >/dev/null
check "a new code stops the old phone's alerts" "$(test -e "$DIR/phones.json" && echo kept || echo gone)" "^gone$"
{ kill $RELAY; wait $RELAY; } 2>/dev/null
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
check "...but it can't run anything here" "$(printf 'new\t\t\tid\n' | nc -U "$DIR/ssh.sock")" "not from another machine"
check "...nor speak for a pane that isn't its own" "$(printf 'agent\tworking\t11111111-1111-1111-1111-111111111111\n' | nc -U "$DIR/ssh.sock")" "not from another machine"
check "...and a plan-limit question from it gets silence, not an error" "x$(printf 'usage-gate\t11111111-1111-1111-1111-111111111111\tx\n' | nc -U "$DIR/ssh.sock")" "^x$"
$CLI send 'env -u CLAUDE_CONFIG_DIR jmux hooks setup\n' "$SSHP" >/dev/null
i=0; until grep -qs claude-hook "$DIR/remote/.claude/settings.json" || [ $i -gt 40 ]; do sleep 0.25; i=$((i+1)); done
check "'jmux hooks setup' on the host sets up that machine" "$(cat "$DIR/remote/.claude/settings.json")" "jmux claude-hook || true"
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
    buf = b''; end = time.time() + (15 if mode == 'keys' else 4)
    while time.time() < end and not (mode == 'keys' and b'[27u' in buf):
        r, _, _ = select.select([0], [], [], 0.2)
        if r: buf += os.read(0, 256)
        if b'[?1u' in buf: open(out + '.ready', 'w').close()   # the mode is on: keys can come now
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
$CLI type "python3 $DIR/kitty.py $DIR/keys.out keys\r" >/dev/null; i=0; until [ -e "$DIR/keys.out.ready" ] || [ $i -gt 60 ]; do sleep 0.2; i=$((i+1)); done
$CLI press return shift >/dev/null; sleep 0.3; $CLI press escape >/dev/null
i=0; until [ -s "$DIR/keys.out" ] || [ $i -gt 80 ]; do sleep 0.2; i=$((i+1)); done
check "kitty keyboard: an app can turn it on and ask" "$(cat "$DIR/keys.out" 2>/dev/null)" '\\x1b\[?1u'
check "...Shift+Return arrives as its own key (CSI 13;2u)" "$(cat "$DIR/keys.out" 2>/dev/null)" '\\x1b\[13;2u'
check "...and Escape is no longer a bare ESC (CSI 27u)" "$(cat "$DIR/keys.out" 2>/dev/null)" '\\x1b\[27u'
$CLI type "clear; python3 $DIR/kitty.py $DIR/gfx.out gfx\r" >/dev/null
i=0; until [ -s "$DIR/gfx.out" ] || [ $i -gt 40 ]; do sleep 0.2; i=$((i+1)); done
check "kitty graphics: the query is answered OK" "$(cat "$DIR/gfx.out" 2>/dev/null)" 'Gi=31;OK'
$CLI snapshot "$SHOTS/kitty-image.png" >/dev/null
$CLI key w cmd,shift >/dev/null; sleep 0.3

# jmux doctor (46.0), with a PATH and tools of its own
mkdir -p "$DIR/doc" "$DIR/claude"; printf '#!/bin/sh\n' > "$DIR/doc/claude"; printf '#!/bin/sh\n[ "$1 $2" = "auth token" ] && [ -e "%s/doc/in" ]\n' "$DIR" > "$DIR/doc/gh"; echo old > "$DIR/doc/jmux"; chmod +x "$DIR/doc/"*
doc() { PATH="$DIR/doc:/usr/bin:/bin" JMUX_GH="$DIR/doc/gh" JMUX_XCRUN=/usr/bin/true "$CLI" doctor; }
DO=$(doc; echo "rc=$?")
check "doctor finds what isn't set up" "$(printf '%s' "$DO" | grep FIX | sed 's/:.*//;s/ *FIX *//' | tr '\n' '|')|$(printf '%s' "$DO" | tail -2 | tr '\n' '|')" "^the jmux command is from another version|claude doesn't report to jmux (not installed)|Claude's status line doesn't reach jmux, so no plan meter or costs|gh isn't signed in||4 to fix.|rc=1$"
check "...with the command that fixes each" "$(printf '%s' "$DO" | grep -A1 'FIX' | grep -c 'ln -sf\|jmux hooks setup\|gh auth login')" "^4$"
$CLI hooks setup --claude "$DIR/claude/settings.json" --codex "$DIR/doc/codex.toml" >/dev/null; touch "$DIR/doc/in"; rm "$DIR/doc/jmux"; ln -s "$PWD/build/jmux.app/Contents/Resources/bin/jmux" "$DIR/doc/jmux"
DO=$(doc; echo "rc=$?")
check "...and says when it's all there" "$(printf '%s' "$DO" | grep -c FIX)|$(printf '%s' "$DO" | tail -2 | tr '\n' '|')" "^0|Everything jmux needs is set up.|rc=0$"
check "doctor works with jmux closed, and says that too" "$(JMUX_SOCKET="$DIR/none.sock" doc | grep FIX)" "jmux isn't running"
$CLI hooks remove --claude "$DIR/claude/settings.json" --codex "$DIR/doc/codex.toml" >/dev/null; rm -f "$DIR/claude/settings.json"
# The first launch says hello, once
WD="$DIR/first"; mkdir -p "$WD/qa" "$WD/cfg"
first() { JMUX_WELCOME=1 JMUX_QA_DIR="$WD/qa" JMUX_SOCKET="$WD/qa/jmux.sock" XDG_CONFIG_HOME="$WD/cfg" "$APP" >>"$WD/log" 2>&1 & i=0; until JMUX_SOCKET="$WD/qa/jmux.sock" $CLI ping 2>/dev/null | grep -q pong || [ $i -gt 60 ]; do sleep 0.1; i=$((i+1)); done; sleep 1.5; JMUX_SOCKET="$WD/qa/jmux.sock" $CLI read --lines 40 | grep -c 'Welcome to jmux'; JMUX_SOCKET="$WD/qa/jmux.sock" $CLI quit >/dev/null 2>&1; sleep 1; }
check "the first launch says hello above the prompt" "$(first)" "^1$"
check "...and later ones don't add another" "$(first)" "^[01]$"
check "jmux welcome prints it again, plain" "$($CLI welcome | head -1)" "^Welcome to jmux.$"

# Prompts on a schedule: times are read against a fixed moment, Wed 16 Dec 2026 10:00 here
WED=$(python3 -c 'import datetime; print(int(datetime.datetime(2026, 12, 16, 10, 0).timestamp()))'); sr() { printf 'schedule\t%s\t%s\t%s\n' "$1" "$2" "${3:-}" | nc -U "$JMUX_SOCKET"; }
nx() { for w in "$@"; do sr next "$w" $WED | tr '\n' ','; done; }
check "schedule: once, later today or tomorrow" "$(nx 'in 90m' 18:30 9am 'tomorrow 11:00' 'tomorrow at 7:15pm')" "^Wed 16 Dec 11:30,Wed 16 Dec 18:30,Thu 17 Dec 09:00,Thu 17 Dec 11:00,Thu 17 Dec 19:15,$"
check "...and again and again" "$(nx 'every 2h' 'every day 9:00' 'every weekend 8:00' 'every mon,thu 9:00' 'every wednesday 10:00' 'daily 12am')" "^Wed 16 Dec 12:00,Thu 17 Dec 09:00,Sat 19 Dec 08:00,Thu 17 Dec 09:00,Wed 23 Dec 10:00,Thu 17 Dec 00:00,$"
check "...Friday's weekday run is followed by Monday's" "$(sr next 'every weekday 9:00' $((WED + 2 * 86400)))" "^Mon 21 Dec 09:00$"
check "...and nonsense is refused" "$(nx whenever 25:00 13pm 9 'every 1m' 'every blursday 9:00' 'in 2x' '')" "^\(error,\)\{8\}$"
mkdir -p "$DIR/sched"; insched() { (cd "$DIR/sched" && "$OLDPWD/$CLI" schedule "$@" 2>&1); }
check "jmux schedule explains itself when it can't read the time" "$(insched 'now and then' 'hi'; echo "rc=$?")" "^error: .*isn't a time jmux knows"
check "jmux schedule takes a time and a prompt" "$(insched 'every day 9:00' "say it's done" --agent 'echo ran:')" "^schedule 1: first run .* 09:00, while jmux is open$"
NXT=$(python3 -c 'import json, sys; print(int(json.load(open(sys.argv[1]))[0]["next"]) + 978307200)' "$DIR/schedule.json"); CUR=$(field 1)
sr tick $((NXT - 60)) >/dev/null
check "...nothing runs early" "$($CLI list | grep -c "say it's done")" "^0$"
sr tick $((NXT + 5)) >/dev/null; sleep 1.5
SW=$($CLI list --json | python3 -c "import json,sys; print([w['panes'][0]['id'] for w in json.load(sys.stdin) if w['name'].startswith('say it')][0])")
check "...on time it starts the agent with the prompt, in its folder" "$($CLI read "$SW" --lines 8)" "^ran: say it's done"
check "...without taking you away from where you are" "$(field 1)" "^$CUR$"
check "...and says so" "$(insched | tail -1)" "ran .* 09:00$"
$CLI agent working "$SW" >/dev/null
sr tick $((NXT + 86400 + 5)) >/dev/null
check "...the next one waits its turn while that agent works" "$(insched | tail -1)|$($CLI list | grep -c "say it's done")" "skipped .*still going|1$"
$CLI agent idle "$SW" >/dev/null; sr run 1 >/dev/null; sleep 0.6
check "...and goes to the same agent once it's free" "$($CLI list | grep -c "say it's done")|$($CLI agent "" "$SW")" "^1|working$"
sr tick $((NXT + 5 * 86400 + 7200)) >/dev/null
check "...one missed by hours is skipped, not started late" "$(insched | tail -1)" "missed .*closed or the Mac was asleep$"
check "jmux schedule remove" "$(insched remove 1)|$(insched)" "^ok|nothing scheduled"
$CLI agent off "$SW" >/dev/null; $CLI close --workspace "say it's done" --force >/dev/null

# What sessions cost (46.0): Claude's running totals, kept per session and day
python3 - "$DIR/costs.json" <<'PY'
import datetime, json, sys, time  # one session from 40 days ago, as an earlier run of jmux would have left it
day = (datetime.date.today() - datetime.timedelta(days=40)).isoformat()
json.dump({"c-0": {"name": "old", "project": "old", "model": "Opus 5.5", "counter": 9.5, "ran": 1000, "days": {day: 9.5}, "last": time.time() - 978307200 - 40 * 86400}}, open(sys.argv[1], "w"))
PY
check "cost: nothing yet today, or this month" "$($CLI cost | head -1)|$($CLI cost month | head -1)" "^\$0.00 today, at API prices.*|\$0.00 in the last 30 days"
check "...and older sessions are still there" "$($CLI cost all | tail -1 | tr -s ' ')" "^ \$9.50 old Opus 5.5$"
check "...and an unknown window is refused" "$($CLI cost yesterday 2>&1; echo "rc=$?")" "rc=2"
git init -q -b main "$DIR/shop"; git -C "$DIR/shop" -c user.name=qa -c user.email=qa@localhost commit -q --allow-empty -m init
$CLI new "$DIR/shop" till >/dev/null; sleep 1.2; CA=$($CLI list --json | python3 -c "import json,sys; print([w['panes'][0]['id'] for w in json.load(sys.stdin) if w['name']=='till'][0])")
cs() { printf '{"session_id":"%s","model":{"display_name":"Opus 5.5"},"workspace":{"project_dir":"%s"},"cost":{"total_cost_usd":%s,"total_duration_ms":%s}}' "$1" "$2" "$3" "$4" | JMUX_PANE_ID=$5 $CLI statusline >/dev/null; sleep 0.4; }
cs c-1 "$DIR/shop" 1.50 60000 "$CA"; cs c-1 "$DIR/shop" 2.25 90000 "$CA"; cs c-1 "$DIR/shop" 2.20 89000 "$CA"
check "cost follows a session's running total, and a late report adds nothing" "$($CLI cost | tail -1 | tr -s ' ')" "^ \$2.25 till main · Opus 5.5$"
cs c-1 "$DIR/shop" 0.50 1000 "$CA"
check "...a resumed session starts its counter again and keeps what it spent" "$($CLI cost | head -1)" "^\$2.75 today"
cs c-2 "$DIR/elsewhere" 4.00 5000 ""
check "...one outside jmux goes by its folder, biggest first" "$($CLI cost | awk 'NR>1{print $1, $2}' | tr '\n' ' ')" "^\$4.00 elsewhere \$2.75 till $"
WO=$($CLI worktree feat-cost "$DIR/shop"); sleep 1.2; CW=$($CLI list --json | python3 -c "import json,sys; print([w['panes'][0]['id'] for w in json.load(sys.stdin) if w['id']=='$WO'][0])")
cs c-3 "$DIR/shop-worktrees/feat-cost" 1.00 5000 "$CW"
check "...a worktree counts under its repo" "$($CLI cost week --by project | tail -2 | tr -s ' ' | tr '\n' '|')" "^ \$4.00 elsewhere 1 session| \$3.75 shop 2 sessions|$"
check "...and days add up" "$($CLI cost month --by day | tail -1 | tr -s ' ')" "^ \$7.75 $(date +%Y-%m-%d) 3 sessions$"
sleep 2; check "...kept in a file only you can read" "$(stat -f %Lp "$DIR/costs.json")" "^600$"
$CLI close --workspace "$WO" --force >/dev/null; $CLI close --workspace till --force >/dev/null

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
# Codex: its limits come from the newest session file, without any setup
check "no Codex sessions, no Codex meter" "$($CLI usage tick | grep -c '^codex')" "^0$"
CX="$DIR/codex/sessions/$(date +%Y/%m/%d)"; mkdir -p "$CX" "$DIR/codex/sessions/2025/01/02"
cx() { printf '{"timestamp":"'"${TS:-$(date -u +%Y-%m-%dT%H:%M:%S.000Z)}"'","type":"event_msg","payload":{"type":"token_count","info":null,"rate_limits":{"limit_id":%s,"primary":{"used_percent":%s,"window_minutes":300,"resets_at":%s},"secondary":{"used_percent":%s,"window_minutes":10080,"resets_at":%s}}}}\n' "$1" "$2" "$3" "$4" "$5"; }
cx null 77 $((NOW+60)) 78 $((NOW+60)) > "$DIR/codex/sessions/2025/01/02/rollout-old.jsonl"; touch -t 202501020000 "$DIR/codex/sessions/2025/01/02/rollout-old.jsonl"
{ cx null 11 $R5 12 $R7; cx '"codex"' 41.6 $R5 63 $R7; cx '"codex_other"' 99 $R5 99 $R7; echo '{"type":"response_item","payload":{"text":"no \"rate_limits\" here"}}'; } > "$CX/rollout-new.jsonl"
check "Codex's limits are the plan's last ones in its newest session" "$($CLI usage tick | grep '^codex' | tr '\t\n' '  ')" "^codex-5h 42 $R5 codex-7d 63 $R7 $"
check "...next to Claude's" "$($CLI usage | head -1 | cut -f1-2)" "^5h	61$"
$CLI snapshot "$SHOTS/plan-meter-codex.png" >/dev/null
cxm() { $CLI usage tick | grep '^codex' | cut -f1,2 | tr '\t\n' '  '; }
python3 -c 'print("{\"type\":\"response_item\",\"payload\":\"" + "x" * 1300000 + "\"}")' >> "$CX/rollout-new.jsonl"
check "...found behind a reply of over a megabyte" "$(cxm)" "^codex-5h 42 codex-7d 63 $"
{ TS=$(date -u -v-3H +%Y-%m-%dT%H:%M:%S.000Z) cx null 30 $R5 31 $R7; echo '{"type":"event_msg","payload":{"type":"user_message"}}'; } > "$CX/rollout-idle.jsonl"; touch -t "$(date -v+1M +%Y%m%d%H%M)" "$CX/rollout-idle.jsonl"
check "...typing into an idle session doesn't bring back its old limits" "$(cxm)" "^codex-5h 42 codex-7d 63 $"
for d in 1 2 3 4 5 6 7 8 9; do mkdir -p "$DIR/codex/sessions/2025/02/0$d"; done
TS=$(date -u -v+1S +%Y-%m-%dT%H:%M:%S.000Z) cx null 51 $R5 64 $R7 >> "$DIR/codex/sessions/2025/01/02/rollout-old.jsonl"; touch -t "$(date -v+1M +%Y%m%d%H%M)" "$DIR/codex/sessions/2025/01/02/rollout-old.jsonl"
check "...a session resumed after weeks counts, in the folder of the day it began" "$(cxm)" "^codex-5h 51 codex-7d 64 $"
mkdir -p "$DIR/codex2/sessions/2025/01/02"; cx null 7 $R5 8 $R7 > "$DIR/codex2/sessions/2025/01/02/rollout-b.jsonl"
printf 'codex-home = %s\n' "$DIR/codex2" > "$DIR/cfg/jmux/config"
check "...codex-home says where Codex lives" "$(cxm)" "^codex-5h 7 codex-7d 8 $"
unset TS; printf '' > "$DIR/cfg/jmux/config"; rm "$CX/rollout-idle.jsonl" "$DIR/codex/sessions/2025/01/02/rollout-old.jsonl"
cx null 88 $((NOW-9000)) 90 $((NOW-60)) > "$CX/rollout-new.jsonl"
check "...and gone once every window has started again" "$($CLI usage tick | grep -c '^codex')" "^0$"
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
BEFORE=$(wc -l < "$DIR/claude-started" | tr -d " "); VO=$($CLI vault open $VS 2)
i=0; until [ "$(wc -l < "$DIR/claude-started" | tr -d " ")" -gt "$BEFORE" ] || [ $i -gt 60 ]; do sleep 0.25; i=$((i+1)); done
check "open from prompt 2 resumes a fork holding prompt 1" "$(tail -1 "$DIR/claude-started")" '^--resume [0-9a-f]\{8\}-[0-9a-f-]\{22\}[0-9a-f]*$'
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
check "a supervisor gets told how to run the rest" "$($CLI tasks start "$TR/NEXT.md" --agent "sleep 600; echo" --max 1 --supervisor | cut -f2 | tr '\n' ' ')" "^running queued $"
check "stop drops what hasn't started" "$($CLI tasks stop)" "^stopped	1 queued dropped$"
SV=$($CLI list --json | python3 -c "import json,sys; print([w['panes'][0]['id'] for w in json.load(sys.stdin) if w['name']=='Supervisor'][0])")
i=0; until $CLI read "$SV" | tr -d '\n' | grep -q "You are supervising" || [ $i -gt 40 ]; do sleep 0.25; i=$((i+1)); done
check "...the supervisor in its own workspace, with the commands it needs" "$($CLI read "$SV" | tr -d '\n')" "You are supervising coding agents.*jmux tasks merge <number>"
for w in $($CLI list --json | python3 -c "import json,sys; [print(w['id']) for w in json.load(sys.stdin) if w.get('group') in ('TODO.md','NEXT.md')]"); do $CLI select "$w" >/dev/null; $CLI key w cmd,shift >/dev/null; sleep 0.3; done
check "closing a task's workspace drops the task, so the run can end" "$($CLI tasks | cut -f2 | tr '\n' ' ')" "^discarded discarded $"
