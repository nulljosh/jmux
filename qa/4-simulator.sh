# The simulator and Mac apps by name, flows, jmux test, audits, network and performance.
# Run by qa.sh, which sources qa/setup.sh and starts a fresh jmux first.

$CLI send 'cd /tmp && clear\n' >/dev/null; sleep 1.5; mkdir -p "$DIR/cfg/jmux"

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
  "simctl io") [ "$4" = recordVideo ] && { eval "f=\${$#}"; echo "Recording started" >&2; trap 'cp "$Q/frame.png" "$f"; echo "Recording completed" >&2; exit 0' INT; while :; do sleep 0.1; done; }
    [ "$(st $3)" = Booted ] || { echo "Unable to take screenshot: Invalid device state: Shutdown" >&2; exit 1; }; eval "f=\${$#}"; cp "$Q/frame.png" "$f" ;;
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
  elif [ "$l" = screen ]; then
    if [ -f "$Q/NOSCREEN" ]; then echo "error screen"; else echo ok; fi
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
check "...and says which permission it needs" "$($CLI mac shot TextEdit "$DIR/te2.png")" '^error: a picture needs Screen Recording access: run jmux mac allow$'
check "...and mac allow asks for it, even with Accessibility on" "$($CLI mac allow)" '^Turn on jmux in System Settings > Privacy & Security > Screen Recording, then try again'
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
(for y in 700 640 580 520 460 400; do uij "{\"role\":\"Button\",\"label\":\"Later\",\"value\":\"\",\"id\":\"\",\"frame\":[24,$y,345,44],\"depth\":1}," ''; command sleep 0.08; done) & MV=$!
command sleep 0.05; check "a tap by name waits for its element to stop moving (iOS drops taps mid-animation)" "$($CLI sim tap Later)|$(hid)" '^tapped Button "Later" at 197,422|tap 0\.5000 0\.4953,$'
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

# 50.0: jmux test --video: what each flow did, as a video
printf 'browser reload\n' > "$DIR/t0/web.flow"; uij '' ''; VO=$(cd "$DIR" && GITHUB_ACTIONS= "$OLDPWD/$CLI" test t/ok.flow t/bad.flow t0/web.flow --video --out vid)
check "jmux test --video records each simulator flow" "$(ls "$DIR/vid/videos" | tr '\n' ' ')|$(printf '%s\n' "$VO" | grep -c '^    video: .*/vid/videos/0[12]-[a-z]*.mp4$')" "^01-ok.mp4 02-bad.mp4 |2$"
check "...with simctl told to finish the file, not killed" "$(cmp -s "$DIR/vid/videos/01-ok.mp4" "$DIR/frame.png" && echo whole)|$(pgrep -f 'io .* recordVideo' | wc -l | tr -d ' ')" "^whole|0$"
VO=$(cd "$DIR" && GITHUB_ACTIONS= "$OLDPWD/$CLI" test t/ok.flow t/bad.flow --video failed --out vid2)
check "...or only the ones that failed" "$(ls "$DIR/vid2/videos" | tr '\n' ' ')" "^02-bad.mp4 $"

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
python3 -m http.server "$UP" --bind 127.0.0.1 --directory "$DIR/up" >/dev/null 2>&1 & UPID=$!; answers "$UP"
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
