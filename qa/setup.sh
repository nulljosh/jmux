# What every QA file needs: a private socket and config, stand-ins for ssh, gh, xcrun and claude, and check().
# Sourced by qa.sh, from the repo root.
APP=build/jmux.app/Contents/MacOS/jmux
DIR=$(mktemp -d /tmp/jmuxqa.XXXX)
SHOTS=${1:-$DIR}
mkdir -p "$SHOTS" "$DIR/cfg/ghostty" "$DIR/tmp"
export TMPDIR="$DIR/tmp"  # files running side by side never see each other's leftovers
# Ports: every listener has a range of its own (10000, 20000, 30000, 39000, 40000 up), for the same reason.
unset JMUX_PANE_ID JMUX_WORKSPACE_ID  # when QA runs inside jmux, never aim at the real app's panes
export JMUX_LONG_RUN=2 JMUX_QA=1 JMUX_QA_DIR="$DIR" JMUX_SOCKET="$DIR/jmux.sock" XDG_CONFIG_HOME="$DIR/cfg"
# jmux ssh talks to a stand-in ssh: the "remote" is a folder here, and -R becomes a symlink to the socket.
export JMUX_SSH="$DIR/fake-ssh" JMUX_SSH_CONFIG="$DIR/ssh_config"
export JMUX_APPEARANCE=dark   # light:/dark: themes pick the dark half, whatever this Mac is set to
# The session vault reads Claude Code's sessions from here, never the real ~/.claude, and runs a stand-in claude.
export CLAUDE_CONFIG_DIR="$DIR/claude" JMUX_CLAUDE="$DIR/fake-claude"
# Flows read Keychain secrets through a stand-in security: items are files in $DIR/keychain.
export GEMINI_CLI_HOME="$DIR/gemini" CODEX_HOME="$DIR/codex" JMUX_DETECT_QUIET=1.5
export JMUX_SECURITY="$DIR/security"
export JMUX_PACK_KEY="$DIR/pack-key" JMUX_PACK_HOST="file://$DIR/host" JMUX_CATALOG="file://$DIR/cat/index.json"   # packs: a key, a GitHub and a catalog of its own
export JMUX_RUNS="$DIR/runs"   # the history of test runs, also for the hidden jmux that jmux test starts
export JMUX_CRASH_DIR="$DIR/crashes"; mkdir -p "$DIR/crashes"   # simulator crash reports land here, not in ~/Library
printf '#!/bin/sh\necho "  153600"\n' > "$DIR/ps"; chmod +x "$DIR/ps"; export JMUX_PS="$DIR/ps"   # sim perf's memory reads: 150 MB
printf '#!/bin/sh\necho "$*" >> "%s/claude-started"\necho "fake-claude $*"\n' "$DIR" > "$DIR/fake-claude"; chmod +x "$DIR/fake-claude"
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
# On a slow Mac (GitHub's are) every fixed wait in the checks is JMUX_SLOW times as long.
case "${JMUX_SLOW:-1}" in 1) ;; *) sleep() { command sleep "$(awk -v s="$1" -v k="$JMUX_SLOW" 'BEGIN { print s * k }')"; } ;; esac
# A server started in the background is there once its port answers.
answers() { i=0; until nc -z 127.0.0.1 "$1" 2>/dev/null || [ $i -gt 150 ]; do command sleep 0.1; i=$((i+1)); done; }
fails=0; ran=0; PID=
failed=   # every FAIL so far: qa.sh says them again at the end, where a long log is still whole
last=$(date +%s)
check() { ran=$((ran+1)); now=$(date +%s); took=; [ $((now - last)) -lt 10 ] || took=" [$((now - last))s]"; last=$now  # a slow one says so
  if [ "$2" = "$3" ] || printf '%s' "$2" | grep -q -- "$3"; then echo "PASS $1$took"; else echo "FAIL $1 (got: $2 | want: $3)"; fails=$((fails+1)); failed="${failed}FAIL $1 (got: $2 | want: $3)
"; fi; }
field() { $CLI state | cut -f"$1"; }
launch() {
  "$APP" >>"$DIR/log" 2>&1 & PID=$!
  i=0; until $CLI ping 2>/dev/null | grep -q pong || [ $i -gt 60 ]; do sleep 0.1; i=$((i+1)); done
}
clean_prompt() { $CLI send "PROMPT='%F{8}%1~%f %F{blue}❯%f '; clear\\n" "$1" >/dev/null; }

# A page for the browser checks.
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
