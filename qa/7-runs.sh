# Test runs: the history, flaky flows, only what a change touches, shares of a run, and GitHub's Macs (a stand-in gh).
# Run by qa.sh, which sources qa/setup.sh and starts a fresh jmux first.

$CLI send 'cd /tmp && clear\n' >/dev/null; sleep 1.5
J="$PWD/$CLI"; export GITHUB_ACTIONS= GITHUB_STEP_SUMMARY=
R="$DIR/web"; mkdir -p "$R/flows/shared" "$R/src/good" "$R/src/bad"
git init -q --bare "$DIR/origin.git"; git -C "$R" init -q -b main; git -C "$R" config user.email qa@example.com; git -C "$R" config user.name QA; git -C "$R" remote add origin "$DIR/origin.git"
cp "$DIR/page.html" "$R/flows/page.html"; echo 1 > "$R/src/good/a.js"; echo 1 > "$R/src/bad/b.js"; echo 1 > "$R/README"
printf 'browser open page.html\nbrowser wait text "Sign in"\n' > "$R/flows/shared/start.flow"
printf '# The good page\n# covers: src/good/**\nbrowser open page.html\nbrowser wait text "Sign in"\n' > "$R/flows/good.flow"
printf '# covers: src/bad/*\nbrowser open page.html\nbrowser wait text "Nope" --timeout 1\n' > "$R/flows/bad.flow"
git -C "$R" add -A; git -C "$R" commit -qm base; git -C "$R" push -q origin main
in_() { (cd "$R" && "$@"); }

# 71: the history
check "a project starts without a history" "$(in_ "$J" runs)|$(in_ "$J" runs show 2>&1)" "^no runs here yet (jmux test)|no runs here yet"
in_ "$J" test >/dev/null; in_ "$J" test flows/good.flow >/dev/null
check "every jmux test is kept, newest first" "$(in_ "$J" runs | awk '{print $1, $5, $6, $8, $9}' | tr '\n' ',')" "^2 PASS 1/1 main $(git -C "$R" rev-parse --short=7 HEAD),1 FAIL 1/2 main "
check "...with why a flow failed, and its picture" "$(in_ "$J" runs show 1 | sed -n '2,3p' | tr '\n' '|')|$(test -s "$(in_ "$J" runs show 1 | sed -n 4p | tr -d ' ')" && echo png)" "^FAIL flows/bad.flow ([0-9.]*s)|    timed out waiting for text Nope||png$"
check "...for you alone to read" "$(stat -f %Lp "$DIR/runs")" "^700$"
(cd "$R/flows" && JMUX_SOCKET="$DIR/nothing.sock" "$J" test good.flow >/dev/null 2>&1)
check "...a hidden jmux's too, under the flow's place in the repo" "$(in_ "$J" runs show 3 | sed -n 2p)" "^PASS flows/good.flow"
echo 2 > "$R/src/good/a.js"; in_ "$J" test flows/good.flow >/dev/null
check "...and it says when there were changes on top" "$(in_ "$J" runs | head -1)" "and changes$"
check "another project's runs stay out of it" "$(cd "$DIR" && "$J" runs)|$(cd "$DIR" && "$J" runs --all | wc -l | tr -d ' ')" "^no runs here yet (jmux test)|4$"

# 72: flaky
check "nothing is flaky to begin with" "$(in_ "$J" runs flaky)" "^none: no flow both passed and failed at one commit"
printf '<h1 id=n></h1><script>const k = location.pathname, n = (+localStorage[k] || 0) + 1; localStorage[k] = n; document.getElementById("n").textContent = n %% 2 ? "odd time" : "even time"</script>\n' > "$R/flows/flip.html"
printf 'browser open flip.html\nbrowser wait text "even time" --timeout 1\n' > "$R/flows/flip.flow"; git -C "$R" add -A; git -C "$R" commit -qm flip
check "a flow that fails can have another go, and says so" "$(in_ "$J" test flows/flip.flow --retries 1 | head -1)" "^PASS flows/flip.flow (2 steps, [0-9.]*s, try 2)$"
check "...and is called flaky" "$(in_ "$J" runs flaky | tr -s ' ')" "^flows/flip.flow failed 1 of 1 timed out waiting for text even time"
in_ "$J" test flows/flip.flow >/dev/null; in_ "$J" test flows/flip.flow >/dev/null
check "...as is one that passes and fails at one commit" "$(in_ "$J" runs flaky | tr -s ' ' | cut -d' ' -f1-5)" "^flows/flip.flow failed 2 of 3$"
check "...a flow that always fails isn't" "$(in_ "$J" runs flaky | grep -c bad.flow)" "^0$"
check "a retry that fails too is a failure" "$(in_ "$J" test flows/bad.flow --retries 1 | head -1)" "^FAIL flows/bad.flow (2 tries)$"

# 78 and 80: compare, and the write-up
A1=$(in_ "$J" runs | head -1 | awk '{print $1}'); sed -i '' 's/Nope/Sign in/' "$R/flows/bad.flow"; in_ "$J" test flows/bad.flow >/dev/null
check "compare says what broke and what's fixed" "$(in_ "$J" runs compare | tail -1)|$(in_ "$J" runs compare $((A1 + 1)) "$A1" | tail -1)" "^fixed    flows/bad.flow|broke    flows/bad.flow: timed out"
check "...or what's new and gone" "$(in_ "$J" runs compare 2 1 | tail -1)|$(in_ "$J" runs compare 1 2 | tail -1)" "^new      flows/bad.flow, and it fails: .*|gone     flows/bad.flow$\|^new "
check "the report is for a pull request" "$(in_ "$J" runs report 1 | sed -n '1p;3p;7p' | tr '\n' '~')" "^### ❌ jmux flows~1 of 2 flows passed in .* at [0-9a-f]*.~| .flows/bad.flow. | 3 | timed out"
cat > "$DIR/gh2" <<GH
#!/bin/sh
echo "\$*" >> "$DIR/gh.log"; [ "\$1 \$2" = "pr comment" ] && cat > "$DIR/comment.md"; exit 0
GH
chmod +x "$DIR/gh2"; JMUX_GH="$DIR/gh2" in_ "$J" runs report 1 --pr
check "...and goes there when you say so" "$(cat "$DIR/gh.log")|$(head -1 "$DIR/comment.md")" "^pr comment --body-file -|### ❌ jmux flows$"
check "on GitHub it's the job's summary" "$(cd "$R" && GITHUB_STEP_SUMMARY="$DIR/sum.md" "$J" test flows/good.flow >/dev/null; head -1 "$DIR/sum.md")" "^### ✅ jmux flows$"

# 73: only what the change touches
git -C "$R" add -A; git -C "$R" commit -qm more; git -C "$R" push -q origin main; git -C "$R" checkout -qb work; rm "$R/flows/flip.flow"; git -C "$R" commit -qam "no flip"; git -C "$R" push -q origin work:main; git -C "$R" fetch -q
check "with nothing changed, nothing has to run" "$(in_ "$J" test --changed 2>/dev/null)" "^PASS 0/0 flows: nothing you changed needs one$"
echo 3 > "$R/src/good/a.js"
check "a change runs the flows that cover it" "$(in_ "$J" test --changed 2>&1 | grep -v '^PASS [0-9]*/' | sed 's/ (.*//' | tr '\n' '|')" "^skipped 1 flow that nothing you changed touches|PASS flows/good.flow|$"
git -C "$R" commit -qam good; echo 4 > "$R/README"
check "...committed or not, since the branch began" "$(in_ "$J" test --changed 2>/dev/null | sed 's/ (.*//' | head -1)" "^PASS flows/good.flow$"
printf 'include start\n' > "$R/flows/uses.flow"; git -C "$R" add -A; git -C "$R" commit -qm uses; git -C "$R" push -q origin work:main; git -C "$R" fetch -q; echo '# more' >> "$R/flows/shared/start.flow"
check "...a shared flow's change runs what includes it, and a flow that covers nothing in particular always runs" "$(in_ "$J" test --changed 2>/dev/null | grep -c '^PASS flows/uses.flow')" "^1$"
git -C "$R" checkout -q flows

# 74: shares of a run
S1=$(in_ "$J" test --shard 1/2 | grep -o 'flows/[a-z]*.flow' | sort | tr '\n' ' '); S2=$(in_ "$J" test --shard 2/2 | grep -o 'flows/[a-z]*.flow' | sort | tr '\n' ' ')
check "two Macs split the flows without talking" "$(printf '%s%s' "$S1" "$S2" | tr ' ' '\n' | sort | tr '\n' ' ')|$([ -n "$S1" ] && [ -n "$S2" ] && echo both)" "^ *flows/bad.flow flows/good.flow flows/uses.flow |both$"
check "...a share of nothing passes, a share that isn't one is refused" "$(in_ "$J" test flows/good.flow --shard 2/2)|$(in_ "$J" test --shard 0/2 2>&1)" "^PASS 0/0 flows: none left for part 2/2|error: --shard is like 1/2$"

# 75 to 77: on GitHub's Macs. The stand-in gh runs the pushed branch's flows here, a hidden jmux for each share, like the workflow does.
check "--cloud needs its workflow" "$(in_ "$J" test --cloud 2>&1)" "^error: this commit has no .github/workflows/jmux.yml"
check "cloud setup writes it" "$(in_ "$J" cloud setup --macs 2 --build 'echo one
echo two' 2>/dev/null)|$(grep -c 'part: \[1, 2\]\|--shard ${{ matrix.part }}/2\|^          echo t' "$R/.github/workflows/jmux.yml")|$(ruby -ryaml -e 'y = YAML.load_file(ARGV[0]); puts y["jobs"]["flows"]["steps"].size' "$R/.github/workflows/jmux.yml")" "^wrote .github/workflows/jmux.yml: 2 Macs for flows|3|5$"
check "...and won't write over one" "$(in_ "$J" cloud setup 2>&1)" "^error: .github/workflows/jmux.yml is there already"
git -C "$R" add -A; git -C "$R" commit -qm workflow
cat > "$DIR/gh3" <<GH
#!/bin/sh
C="$DIR/cloud"; echo "\$*" >> "$DIR/gh3.log"
case "\$1 \$2" in
  "run list") [ -e "\$C" ] || { git clone -q --branch "\$4" "$DIR/origin.git" "\$C"; echo "\$4" > "$DIR/ref"; git -C "\$C" ls-files > "$DIR/pushed"; }; echo 77 ;;
  "run view") case "\$5" in url) echo https://github.com/x/y/actions/runs/77 ;; *)
    if [ -e "\$C/done" ]; then echo "completed failure"; echo "flows (1): success"; echo "flows (2): failure"; else touch "\$C/done"; echo "in_progress "; echo "flows (1): in_progress"; fi ;; esac ;;
  "run download") for i in 1 2; do (cd "\$C" && JMUX_RUNS="\$5/jmux-\$i/runs" JMUX_SOCKET="$DIR/nothing.sock" "$J" test flows --shard \$i/2 --out "\$5/jmux-\$i" >/dev/null 2>&1); done ;;
esac
GH
chmod +x "$DIR/gh3"; sed -i '' 's/"Sign in"/"Never there"/' "$R/flows/bad.flow"; git -C "$R" commit -qam "bad again"; echo secret > "$R/notes.txt"
CO=$(cd "$R" && JMUX_GH="$DIR/gh3" JMUX_CLOUD_TICK=0.2 "$J" test --cloud 2>"$DIR/cloud.err"); CS=$?
check "--cloud runs this commit's flows on two Macs and brings the results back as one" "$(printf '%s\n' "$CO" | grep -o '^[PF]A[A-Z]* flows/[a-z]*.flow' | tr '\n' ',')|$CS" "^FAIL flows/bad.flow,PASS flows/good.flow,PASS flows/uses.flow,|1$"
check "...pictures too" "$(test -s "$(printf '%s\n' "$CO" | grep 'png$' | head -1 | tr -d ' ')" && echo png)" "^png$"
check "...into the history, with where it ran" "$(in_ "$J" runs | head -1)" "FAIL 2/3 .* work [0-9a-f]* on github$"
check "...as it goes, with the link" "$(grep -v '^Your' "$DIR/cloud.err" | tr '\n' '|')" "^pushed this commit to jmux-cloud/work-[0-9]*|https://github.com/x/y/actions/runs/77|flows (1): in_progress|flows (1): success|flows (2): failure|"
check "what isn't committed stays here, and it says so" "$(grep -c notes.txt "$DIR/pushed")|$(grep -c "^Your uncommitted changes stay here" "$DIR/cloud.err")" "^0|1$"
check "...the branch it pushed is gone after" "$(git -C "$R" ls-remote origin 'refs/heads/jmux-cloud/*' | wc -l | tr -d ' ')" "^0$"
rm -rf "$DIR/cloud"; H=$(git -C "$R" rev-parse HEAD); (cd "$R" && JMUX_GH="$DIR/gh3" JMUX_CLOUD_TICK=0.2 "$J" test --cloud --with-changes >/dev/null 2>&1)
check "--with-changes takes it along, and leaves yours as it was" "$(grep -c notes.txt "$DIR/pushed")|$([ "$(git -C "$R" rev-parse HEAD)" = "$H" ] && echo same)|$(git -C "$R" status --porcelain)" "^1|same|?? notes.txt$"

# 79: the window
$CLI runs window >/dev/null; sleep 1; $CLI snapshot "$SHOTS/runs-window.png" runs >/dev/null; sleep 0.4; $CLI snapshot "$SHOTS/runs-window.png" runs >/dev/null
check "the test runs window draws, and is in the palette" "$(test -s "$SHOTS/runs-window.png" && echo yes)|$($CLI palette 'test runs')" "^yes|Test Runs"; $CLI palette-close >/dev/null
check "the help names all of it" "$($CLI help | grep -c 'jmux test --changed\|jmux test --retries\|jmux test --cloud\|jmux runs')" "^[4-9]$"
