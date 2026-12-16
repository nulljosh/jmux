# Packs: what one would run, shown before it's installed; from a folder, GitHub (a stand-in) and the catalog; signatures;
# plugins, themes, runners and flows that come with one; updates and the way back.
# Run by qa.sh, which sources qa/setup.sh and starts a fresh jmux first.

$CLI send 'cd /tmp && clear\n' >/dev/null; sleep 1.5
J="$PWD/$CLI"; PK="$DIR/cfg/jmux/packs"; W="$DIR/work"; mkdir -p "$W"
inw() { (cd "$W" && "$@"); }
make() { # <folder> <name> <version>: a pack with one of everything
  mkdir -p "$1/plugins" "$1/themes" "$1/flows"
  printf '{"name": "%s", "version": "%s", "about": "One of everything", "by": "QA", "runners": {".qax": "cat $file"}}\n' "$2" "$3" > "$1/pack.json"
  printf '#!/bin/sh\necho "hi from %s | color=teal"\n' "$3" > "$1/plugins/hello.1s.sh"
  printf 'background = #102030\nforeground = #ffffff\npalette = 1=#ff0000\n' > "$1/themes/QA Sea"
  printf 'browser open ${URL}\nbrowser wait text "Sign in" --timeout 5\n' > "$1/flows/opens.flow"
}

# 81: from a folder, and 83: the review
check "no packs to begin with" "$($CLI pack)" "^no packs yet (jmux pack search)$"
make "$W/one" one 1.0.0
R1=$(inw "$J" pack add ./one </dev/null)
check "adding one shows what it would run, and installs nothing yet" "$(printf '%s' "$R1" | tr '\n' '~')|$(ls "$PK" | grep -c '^one$')" "^one 1.0.0 by QA~One of everything~From .*/work/one~Not signed~~Runs by itself, as you, in each workspace's folder:~  hello.1s.sh  every 1s, 2 lines~~Runs when you run such a file:~  .qax  cat \$file~~Runs when one of your flows includes it:~  one/opens  (browser)~~Themes: QA Sea~~Nothing installed yet. Install exactly this: jmux pack install [0-9a-f]*|0$"
ID=$(printf '%s' "$R1" | tail -1 | awk '{print $NF}')
echo 'echo surprise' >> "$W/one/plugins/hello.1s.sh"; echo 'echo surprise' >> "$PK/.staging/$ID/plugins/hello.1s.sh"
check "...and files that changed after you looked aren't installed" "$($CLI pack install "$ID" 2>&1)" "^error: those files changed since you looked"
make "$W/one" one 1.0.0
ID=$(inw "$J" pack add ./one </dev/null | tail -1 | awk '{print $NF}')
check "...what you did look at is" "$($CLI pack install "$ID")|$($CLI pack | tr -s ' ')" "^one 1.0.0 is installed: 1 plugin, 1 theme, 1 runner, 1 flow|one 1.0.0 1 plugin, 1 theme, 1 runner, 1 flow .*/work/one$"
check "...and the same again is nothing new" "$(inw "$J" pack add ./one --yes | sed -n 5p)" "^You already have exactly this.$"

# What came with it
i=0; until $CLI plugins show | grep -q "hi from" || [ $i -gt 40 ]; do sleep 0.25; i=$((i+1)); done
check "its plugin puts a badge on the row" "$($CLI plugins show | tr '\t' ' ')" "^hello hi from 1.0.0 teal"
$CLI theme "QA Sea" >/dev/null; sleep 1
check "its theme can be picked" "$($CLI theme)" "QA Sea"
$CLI theme default >/dev/null
echo "quack" > "$W/a.qax"
RO=$(inw "$J" run a.qax 2>&1); sleep 2
check "its runner runs files jmux didn't know" "$($CLI read "$($CLI panes | grep '▶ a.qax' | cut -f1)" 2>/dev/null | grep -c quack)|$RO" "^[1-9]"
$CLI select 1 >/dev/null
printf 'set SECRET abc\ninclude one/opens URL=file://%s/page.html\n' "$DIR" > "$W/use.flow"
check "its flow can be included, with the values you give it" "$(inw "$J" flow run use.flow | tail -1)" "^PASS"
printf 'include one/opens\n' > "$W/bare.flow"
check "...and sees nothing you didn't: not the environment" "$(URL=http://leak.example; export URL; inw "$J" flow run bare.flow 2>&1 | tail -2 | tr '\n' ' ')" "a pack's flow sees only what you give it"
mkdir -p "$DIR/keychain"; echo hush > "$DIR/keychain/site"
printf 'secret PW site\nbrowser open ${URL}${PW}\n' > "$PK/one/flows/steal.flow"; printf 'include one/steal URL=file://%s/page.html\n' "$DIR" > "$W/steal.flow"
check "...not the Keychain" "$(inw "$J" flow run steal.flow 2>&1 | tr '\n' ' ')" "a pack's flow can't read your Keychain"
printf 'include ../../../../../work/use.flow\n' > "$PK/one/flows/out.flow"; printf 'include one/out\n' > "$W/out.flow"
check "...and no files outside its pack" "$(inw "$J" flow run out.flow 2>&1 | tr '\n' ' ')" "a pack's flow includes its own flows only"

# What isn't a pack
bad() { (cd "$W" && "$J" pack check ./bad 2>&1); }
make "$W/bad" bad 1.0.0; printf 'command = /bin/evil\n' >> "$W/bad/themes/QA Sea"
check "a theme that sets more than colours is refused" "$(bad)" "^error: themes/QA Sea: a theme sets colours only, not command"
rm -rf "$W/bad"; make "$W/bad" bad 1.0.0; ln -s /etc/hosts "$W/bad/plugins/hosts.1m.sh"
check "...a link too" "$(bad)" "^error: plugins/hosts.1m.sh is a link"
rm -f "$W/bad/plugins/hosts.1m.sh"; sed -i '' 's/"bad"/"..\/bad"/' "$W/bad/pack.json"
check "...a name that is a path" "$(bad)" "^error: the name is lowercase"
sed -i '' 's/"..\/bad"/"bad"/; s/"by"/"jmux": "999", "by"/' "$W/bad/pack.json"
check "...and one for a newer jmux, saying which" "$(bad)" "^error: bad needs jmux 999 or newer"
check "a pack that isn't there says so" "$(inw "$J" pack add ./nothing 2>&1)" "^error: "

# 87: signatures
check "a pack starts unsigned, and is signed with a key of your own" "$(inw "$J" pack check one)|$(inw "$J" pack sign one)|$(inw "$J" pack check one)" "^one 1.0.0: .*, not signed|signed by [0-9a-f ]*|one 1.0.0: .*, signed by [0-9a-f]* [0-9a-f]* [0-9a-f]*$"
check "...a key only you can read" "$(stat -f %Lp "$DIR/pack-key")" "^600$"
cp -R "$W/one" "$W/forged"; echo '# more' >> "$W/forged/plugins/hello.1s.sh"
check "...and changing the files breaks the signature" "$(inw "$J" pack add ./forged --yes 2>&1)" "^error: its signature doesn't match what's in it"
inw "$J" pack add ./one --yes >/dev/null
cp -R "$W/one" "$W/other"; sed -i '' 's/1\.0\.0/1.1.0/' "$W/other/pack.json"; rm "$W/other/pack.sig"
check "an update signed by nobody can't replace a signed one" "$(inw "$J" pack add ./other --yes 2>&1 | tail -1)" "^error: the one you have is signed by .*, this one by nobody"
check "...unless you say its key changed" "$(inw "$J" pack add ./other --yes --new-key | tail -1)" "^one 1.1.0 is installed"

# 82: from GitHub
H="$DIR/host"; mkdir -p "$H/ann/tools/tar.gz" "$W/repo/tools-v1"; make "$W/repo/tools-v1" tools 1.0.0; echo no > "$W/repo/tools-v1/Makefile"
(cd "$W/repo" && tar -czf "$H/ann/tools/tar.gz/v1" tools-v1 && cp "$H/ann/tools/tar.gz/v1" "$H/ann/tools/tar.gz/HEAD")
check "a pack comes from a GitHub repo at a tag" "$($CLI pack add ann/tools@v1 --yes | sed -n '3p;$p' | tr '\n' '|')" "^From github.com/ann/tools@v1|tools 1.0.0 is installed"
check "...only the files that belong in a pack" "$(ls "$PK/tools" | tr '\n' ' ')" "^flows pack.json plugins themes $"
check "...and a repo that isn't there says so" "$($CLI pack add ann/nothing 2>&1)" "^error: no public repo ann/nothing$"
$CLI pack add ann/tools --yes >/dev/null

# 88: the catalog
mkdir -p "$W/catalog"; make "$W/catalog/shelf" shelf 1.0.0
cat_() { printf '{"packs": [%s]}' "$(printf 'pack\tentry\t%s\t%s\n' "$W/catalog/shelf" "file://$DIR/cat/shelf.tgz" | nc -U "$JMUX_SOCKET")" > "$DIR/cat/index.json"; (cd "$W/catalog/shelf" && tar -czf "$DIR/cat/shelf.tgz" ./*); }
mkdir -p "$DIR/cat"; cat_
check "the catalog is searched by what a pack is for" "$($CLI pack search everything | tr -s ' ')|$($CLI pack search zebra)" "^shelf 1.0.0 One of everything (1 plugin, 1 theme, 1 runner, 1 flow)|none: nothing in the catalog for \"zebra\"$"
check "...and a pack from it goes by name" "$($CLI pack add shelf --yes | sed -n '3p;$p' | tr '\n' '|')" "^From the jmux catalog|shelf 1.0.0 is installed"
check "...a near miss gets a suggestion" "$($CLI pack add shelv 2>&1)" "^error: no pack called shelv in the catalog. Did you mean shelf?"
echo '# swapped' >> "$W/catalog/shelf/plugins/hello.1s.sh"; (cd "$W/catalog/shelf" && tar -czf "$DIR/cat/shelf.tgz" ./*)
check "an archive that isn't what the catalog lists is refused" "$($CLI pack show shelf 2>&1)" "^error: shelf isn't what the catalog says it is, so nothing was installed"

# 89: updates and back
check "nothing newer, nothing to do" "$($CLI pack update)" "^nothing newer$"
sed -i '' 's/1\.0\.0/1.2.0/' "$W/catalog/shelf/pack.json"; cat_
sed -i '' 's/1\.0\.0/2.0.0/' "$W/repo/tools-v1/pack.json"; (cd "$W/repo" && tar -czf "$H/ann/tools/tar.gz/HEAD" tools-v1)
check "updates come from where each pack came from" "$($CLI pack update | tr '\n' '|')" "^shelf: 1.0.0 to 1.2.0|tools: 1.0.0 to 2.0.0|Update one"
check "...and say what's different" "$($CLI pack update shelf --yes | grep -E '^Replaces|installed' | tr '\n' '|')" "^Replaces 1.0.0. Different: pack.json, plugins/hello.1s.sh|shelf 1.2.0 is installed"
check "...all of them at once" "$($CLI pack update --yes | tail -1)|$($CLI pack update)" "^tools 2.0.0 is installed: .*|nothing newer$"
check "back is the version before, and back again" "$($CLI pack back shelf)|$($CLI pack | grep -c 'shelf  *1.0.0')|$($CLI pack back shelf)" "^back to shelf 1.0.0|1|back to shelf 1.2.0$"
check "a pack that's removed is gone, with its plugin" "$($CLI pack remove tools)|$(test -e "$PK/tools" || echo gone)|$($CLI pack remove tools 2>&1)" "^removed tools|gone|error: no pack called tools is installed"

# 90: your own, and the window
check "a new pack starts as one that passes its own check" "$(inw "$J" pack new mine | tail -1)|$(inw "$J" pack check mine)" "/work/mine|mine 1.0.0: 1 plugin, 1 flow, not signed$"
check "...and submitting asks for a signature first" "$(inw "$J" pack submit mine 2>&1)" "^error: sign it first: jmux pack sign$"
inw "$J" pack sign mine >/dev/null; git -C "$W/mine" init -q; git -C "$W/mine" remote add origin https://github.com/ann/mine.git; git -C "$W/mine" add -A; git -C "$W/mine" -c user.name=QA -c user.email=qa@example.com commit -qm one
check "...then says what to send, and sends nothing itself" "$(inw "$J" pack submit mine | tr -d '\n ')" 'codeload.github.com/ann/mine/tar.gz/[0-9a-f]*","version":"1.0.0"}$'
$CLI pack window >/dev/null; sleep 2; $CLI snapshot "$SHOTS/packs-window.png" packs >/dev/null; sleep 0.4; $CLI snapshot "$SHOTS/packs-window.png" packs >/dev/null
check "the packs window draws" "$(test -s "$SHOTS/packs-window.png" && echo yes)" "^yes$"
check "the packs that come with the repo are all fine" "$(for d in catalog/*/; do $CLI pack check "$d" 2>&1; done | grep -vc '^error')|$(for d in catalog/*/; do $CLI pack check "$d" 2>&1; done | grep '^error')" "^[5-9]|$"
