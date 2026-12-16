# Tasks, part two: spending limits, checks that prove a task is done, and another go.
# Run by qa.sh, which sources qa/setup.sh and starts a fresh jmux first.

$CLI send 'cd /tmp && clear\n' >/dev/null; sleep 1.5; mkdir -p "$DIR/cfg/jmux" "$DIR/said"
R="$DIR/crew"; mkdir -p "$R"
git -C "$R" init -q -b main; git -C "$R" config user.email qa@example.com; git -C "$R" config user.name QA
# The check: a task needs two turns to get right, "hopeless" ones need the --good agent.
cat > "$R/check.sh" <<'C'
t=$(cat turns 2>/dev/null || echo 0)
[ -e good ] && { echo "all good"; exit 0; }
[ ! -e hopeless ] && [ "$t" -ge 2 ] && { echo "all good"; exit 0; }
printf 'running tests\n\033[31mlogin test failed\033[0m after turn %s\n' "$t"; exit 1
C
git -C "$R" add -A; git -C "$R" commit -qm base
# Stand-in agents. "quits" does its turn and leaves; "stays" waits at its prompt for the next thing, like Claude Code.
cat > "$DIR/agent" <<AGENT
#!/bin/sh
J="$PWD/$CLI"; SAID="$DIR/said"
AGENT
cat >> "$DIR/agent" <<'AGENT'
mode=$1; shift; [ "$1" = --good ] && { touch good; shift; }
turn() {
  "$J" agent working; printf '%s\n' "$1" >> "$SAID/$(basename "$PWD" | sed 's/.*-[0-9]-//')"
  case "$1" in *hopeless*) touch hopeless ;; esac
  case "$1" in *slow*) sleep 60 & wait ;; *) sleep 0.4 ;; esac
  echo $(($(cat turns 2>/dev/null || echo 0) + 1)) > turns; git add -A; git commit -qm turn; "$J" agent idle
}
turn "$1"
[ "$mode" = quits ] && exit 0
while IFS= read -r line; do turn "$line"; done
AGENT
chmod +x "$DIR/agent"
t() { $CLI tasks | sed -n "${1}p" | cut -f"$2"; }
until_() { i=0; until [ "$(t "$1" 2)" = "$2" ] || [ $i -gt 120 ]; do sleep 0.25; i=$((i+1)); done; t "$1" 2; }
plan() { printf '# Crew\n' > "$DIR/$1.md"; f="$DIR/$1.md"; shift; for x in "$@"; do printf -- '- [ ] %s\n' "$x" >> "$f"; done; mkdir -p "$R/.plans"; cp "$f" "$R/.plans/"; echo "$R/.plans/$(basename "$f")"; }
done_with() { for n in 1 2 3; do $CLI tasks discard $n >/dev/null; done; }
echo .plans >> "$R/.git/info/exclude"

# 52: a check decides when a task is done
check "a repo has no check to start with" "$(cd "$R" && "$OLDPWD/$CLI" tasks check)" "^no check"
check "...and can have one saved" "$(cd "$R" && "$OLDPWD/$CLI" tasks check 'sh check.sh')|$(git -C "$R" config jmux.tasksCheck)" "^tasks in crew are done when this passes: sh check.sh|sh check.sh$"
EH=$($CLI events head)
$CLI tasks start "$(plan a 'fix login')" --agent "$DIR/agent stays" >/dev/null
check "a failed check goes back to the agent, and the task is done once it passes" "$(until_ 1 done)" "^done$"
check "...the agent hears what failed, without the colours" "$(sed -n 2p "$DIR/said/fix-login")" "^jmux ran the check for this task and .sh check.sh. failed (exit 1). It ended with: running tests | login test failed after turn 1 Find the cause"
check "...typed to the agent, never to the shell" "$(wc -l < "$DIR/said/fix-login" | tr -d ' ')|$($CLI read "$(t 1 3)" | grep -ci 'command not found')" "^2|0$"
check "...automations see each step" "$($CLI events --once --since $EH | cut -f2 | grep '^task-' | tr '\n' ' ')" "^task-started task-checking task-check-failed task-checking task-done $"
check "...and its output is kept" "$($CLI tasks log 1)|$($CLI tasks log 7)" "^all good|error: no task 7$"
check "it merges like any other" "$($CLI tasks merge 1 | cut -f1)" "^merged$"
git -C "$R" rm -q turns; git -C "$R" commit -qm reset
$CLI tasks start "$(plan b 'fix logout')" --agent "$DIR/agent quits" >/dev/null
check "an agent that quits is started again with what failed" "$(until_ 1 done)|$(sed -n 2p "$DIR/said/fix-logout" | cut -c1-48)" "^done|fix logout. jmux ran the check for this task and$"
done_with
$CLI tasks start "$(plan c 'hopeless case')" --agent "$DIR/agent stays" --retries 1 >/dev/null
i=0; until t 1 8 | grep -q '^Check failed' || [ $i -gt 120 ]; do sleep 0.25; i=$((i+1)); done
check "after the retries it's yours, and says why" "$(t 1 2)|$(t 1 8)" "^blocked|Check failed 2 times · sh check.sh$"
check "...and a task whose check failed can't be merged" "$($CLI tasks merge 1)" "^error: task 1 is blocked, not done$"
check "...on its row too" "$($CLI list --json | python3 -c "import json,sys; print([w.get('task') for w in json.load(sys.stdin) if w['name']=='hopeless case'][0])")" "^Check failed 2 times"
$CLI snapshot "$SHOTS/tasks-check.png" >/dev/null

# 53: another go
B1=$(t 1 4); EH=$($CLI events head)
check "retry hands the work to another agent" "$($CLI tasks retry 1 "$DIR/agent stays --good")" "^retrying	.*agent stays --good$"
check "...which gets it over the line, on the same branch" "$(until_ 1 done)|$([ "$(t 1 4)" = "$B1" ] && echo same)" "^done|same$"
check "...knowing there was one before it, and what went wrong" "$(sed -n 3p "$DIR/said/hopeless-case")" "^hopeless case. Another agent worked on this in this folder before you.*git diff main.*Its check did not pass: .sh check.sh. failed (exit 1)"
check "...in one workspace, not two" "$($CLI list --json | python3 -c "import json,sys; print(sum(1 for w in json.load(sys.stdin) if w['name']=='hopeless case'))")" "^1$"
check "retry --fresh starts over on a new branch" "$($CLI tasks retry 1 --fresh | cut -f1)|$([ "$(t 1 4)" = "$B1-try2" ] && echo new)|$(git -C "$R" branch --list "$B1" | wc -l | tr -d ' ')" "^retrying|new|0$"
check "...from the base, with nothing of the old try" "$(until_ 1 done)|$(git -C "$R" rev-list --count "main..$(t 1 4)")" "^done|1$"
check "retrying what isn't there, or hasn't started, says so" "$($CLI tasks retry 9)" "^error: no task 9$"
done_with
$CLI tasks start "$(plan d 'another hopeless one')" --agent "$DIR/agent stays" --retries 0 --then "$DIR/agent stays --good" >/dev/null
check "--then brings in the other agent by itself" "$(until_ 1 done)|$(wc -l < "$DIR/said/another-hopeless-one" | tr -d ' ')" "^done|2$"
done_with
(cd "$R" && "$OLDPWD/$CLI" tasks check off >/dev/null)
check "with the check off, stopping is done" "$($CLI tasks start "$(plan e 'fix menu')" --agent "$DIR/agent stays" | cut -f2)|$(until_ 1 done)|$($CLI tasks log 1)" "^running|done|error: task 1 hasn't been checked$"
done_with

# 51: what a task may spend
cs() { printf '{"session_id":"%s","model":{"display_name":"Opus 5.5"},"workspace":{"project_dir":"%s"},"cost":{"total_cost_usd":%s,"total_duration_ms":%s}}' "$1" "$R" "$2" "$3" | JMUX_PANE_ID=$4 $CLI statusline >/dev/null; sleep 0.4; }
check "a limit has to be money" "$($CLI tasks start "$(plan f 'slow one' 'slow two' 'fix three')" --budget lots)" "^error: budget is in dollars, like 2 or 0.50, not lots$"
check "an option it doesn't know is refused" "$($CLI tasks start "$R/.plans/f.md" --bugdet 2 2>&1; echo "rc=$?")" "^error: jmux tasks start doesn't know --bugdet"
EH=$($CLI events head)
$CLI tasks start "$R/.plans/f.md" --agent "$DIR/agent stays" --max 2 --budget 2 --total 5 >/dev/null
i=0; until [ -s "$DIR/said/slow-two" ] || [ $i -gt 60 ]; do sleep 0.25; i=$((i+1)); done; sleep 0.5
P1=$(t 1 3); P2=$(t 2 3)
cs t-1 1.25 60000 "$P1"
check "a task shows what it has cost" "$(t 1 7)|$(t 2 7)|$(t 1 2)" "^\$1.25||running$"
cs t-1 2.10 90000 "$P1"
check "over its limit it stops, and says so" "$(t 1 2)|$(t 1 8)" "^blocked|Stopped at \$2.10, its \$2.00 limit · jmux tasks budget$"
check "...the others carry on" "$(t 2 2)|$(t 3 2)" "^running|queued$"
check "...and automations hear about it" "$($CLI events --once --since $EH | cut -f2,5 | grep '^task-limit')" "^task-limit	1 \$2.10 slow one$"
$CLI snapshot "$SHOTS/tasks-budget.png" >/dev/null
check "jmux tasks budget shows the limits and the spend" "$($CLI tasks budget | tr '\t\n' ' |')" "^spent \$2.10|each \$2.00|total \$5.00|$"
check "raising one task's limit lets it go on" "$($CLI tasks budget 4 --task 1 | tail -1)|$(t 1 2)|$(t 1 8)" "^task 1	\$4.00|running|$"
check "...and it's told" "$($CLI read "$P1" | tr -d '\n')" "You have more to spend now. Carry on from where you stopped."
cs t-2 1.90 60000 "$P2"; cs t-1 3.20 99000 "$P1"
check "the run's limit stops everyone" "$(t 1 2) $(t 2 2) $(t 3 2)|$(t 2 8)" "^blocked blocked queued|Stopped at \$1.90, the run's \$5.00 limit"
check "...and a new limit has to be money too" "$($CLI tasks budget free --total)" "^error: a limit is in dollars"
check "...until it has more" "$($CLI tasks budget off --total | sed -n 3p)|$(t 1 2) $(t 2 2)" "^total	off|running running$"
check "the money counts under the repo, not the checklist" "$($CLI cost --by project | tail -1 | tr -s ' ')" "^ \$5.10 crew 2 sessions$"
$CLI tasks stop >/dev/null; done_with
check "the help names all of it" "$($CLI help | grep -c 'tasks budget\|tasks check\|tasks retry\|--budget')" "^[3-9]$"
