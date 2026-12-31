W=$RUNNER_TEMP/w; OUT=$PWD/shots; mkdir -p "$W" "$OUT"; sw_vers; xcrun swift --version 2>&1; xcrun --show-sdk-version
grep -n -A12 "ImageVisibility" "$(xcrun --show-sdk-path)/System/Library/Frameworks/AppKit.framework/Headers/NSMenuItem.h" | head -40
clang -fobjc-arc -framework AppKit -o "$W/display" .github/tmp-app/display.m
swiftc -O -o "$W/drive" .github/tmp-app/drive.swift 2>&1 | grep error
make desktop > "$W/engine.txt" 2>&1 & ENGINE=$!
make browser 2>&1 | tail -2
make app 2>&1 | grep -E "error|\*\*\*" -A3
otool -l .build/app/FreeUse.app/Contents/MacOS/FreeUse | grep -A5 LC_BUILD_VERSION

swift test --package-path apps/mac 2>&1 | grep -E "error|Executed" | sort -u
D() { "$W/drive" "$@"; }
APP=com.fezcodev.freeuse
shot() { sleep "${2:-1}"; screencapture -x "$OUT/$1.png"; }
D trusted
"$W/display" > "$W/display.txt" & sleep 6; cat "$W/display.txt"
defaults write com.apple.dock autohide -bool true; killall Dock
wait $ENGINE; tail -3 "$W/engine.txt"; codesign -dv .build/FreeUse.app 2>&1 | grep -E "Identifier|CDHash"
echo "== second make desktop does nothing:"; make desktop 2>&1 | tail -2

mkdir -p "$HOME/.config/freeuse"; CFG=$HOME/.config/freeuse/config.json
openssl rand -hex 32 > "$W/token"; chmod 600 "$W/token"
echo "{\"host\":\"127.0.0.1\",\"port\":47999,\"tokenFile\":\"$W/token\",\"apps\":{\"engine\":\"open-computer-use\",\"allow\":[\"com.apple.TextEdit\",\"com.apple.Notes\",\"com.apple.iCal\",\"com.example.gone\"]},\"tabs\":{\"engine\":\"open-browser-use\",\"browser\":\"brave\"}}" > "$CFG"
mkdir -p ~/Library/LaunchAgents; python3 - "$(command -v node)" "$PWD/bin/freeuse.mjs" "$CFG" "$HOME" <<'P'
import plistlib,sys
n,s,c,h=sys.argv[1:]
plistlib.dump({"Label":"dev.fezco.freeuse.test","ProgramArguments":[n,s,"serve","--config",c],"RunAtLoad":True,"KeepAlive":True,"ProcessType":"Interactive","StandardErrorPath":h+"/Library/Logs/freeuse.log"},open(h+"/Library/LaunchAgents/dev.fezco.freeuse.test.plist","wb"))
P
launchctl bootstrap gui/$(id -u) ~/Library/LaunchAgents/dev.fezco.freeuse.test.plist; sleep 2
echo "== before it is set up"; ditto .build/app/FreeUse.app "$W/FreeUse.app"; open "$W/FreeUse.app"; shot not-set-up 4; D press $APP "Copy"; pbpaste; echo; pkill -f "$W/FreeUse.app"; sleep 1; defaults delete $APP 2>/dev/null
echo "== install"; node bin/freeuse.mjs app --config "$CFG"; ls -la /Applications/FreeUse.app/Contents ~/Library/Application\ Support/FreeUse
open /Applications/FreeUse.app; shot welcome 5; D front; D tree $APP | cut -c1-200
tcc() { sudo sqlite3 "/Library/Application Support/com.apple.TCC/TCC.db" "select service,client,auth_value from access where client like '%freeuse%'"; }
allow() { sleep 2; shot "$1-password" 0; D click 800 558; sleep 1; sudo sqlite3 "/Library/Application Support/com.apple.TCC/TCC.db" "insert or replace into access (service, client, client_type, auth_value, auth_reason, auth_version, flags) values ('$2', 'com.fezcodev.freeuse.open-computer-use', 0, 2, 4, 1, 0)"; }
tile() { D windows $APP | awk '/layer 3/{print $3+260, $4+68; exit}'; }
paused() { python3 -c "import json;c=json.load(open('$CFG'));print({k:c.get(k) for k in ('pausedUntil','appsPaused','tabsPaused','ocuVisualCursor','ocuVirtualDisplay')},c['apps']['allow'])"; }
open -a TextEdit "$PWD/README.md"; sleep 3
node .github/tmp-app/client.mjs "$CFG" x 60 > "$W/agent.txt" 2>&1 & AGENT=$!
sleep 4; open /Applications/FreeUse.app; sleep 2
echo "== guide"; D press $APP "Allow Control apps"; sleep 9; shot guide-1 0
set -- $(tile); D drag $1 $2 900 560 "$OUT/guide-1-drag.png"; allow guide-1 kTCCServiceAccessibility; tcc; D windows $APP; D front
echo "== second"; sleep 4; shot guide-2 0; set -- $(tile); D drag $1 $2 900 275 "$OUT/guide-2-drag.png"; allow guide-2 kTCCServiceScreenCapture; shot guide-2-after 2; tcc; D windows $APP; D front
.build/FreeUse.app/Contents/MacOS/open-computer-use doctor --json; sleep 4
echo "== an agent's session through all of it"; kill $AGENT; cat "$W/agent.txt" | cut -c1-200
D tree $APP | cut -c1-160
plutil -p ~/Library/Group\ Containers/group.com.apple.replayd/ScreenCaptureApprovals.plist | grep -E "=> \{"; ps -axo pid,ppid,command | grep -E "open-computer-use|freeuse.mjs" | grep -v grep | cut -c1-200
shot system-asks 0; D press com.apple.UserNotificationCenter Allow; sleep 1
D press $APP Done; sleep 1; shot home 1; D tree $APP | cut -c1-160
echo "== pause"; D press $APP "Pause for 15 minutes"; sleep 1.5; paused; shot paused 0; node .github/tmp-app/client.mjs "$CFG"
D press $APP Resume; sleep 2; shot resume-asks 0; D key 53; sleep 1; paused; D tree $APP | cut -c1-160 | head -12
echo "== update while it runs, with a build that approves by itself"
rm -rf "$W/src"; cp -R . "$W/src"; sed -i '' 's/approver: OwnerApproval()/approver: TestApproval()/' "$W/src/apps/mac/Sources/FreeUse/App.swift"; echo 'final class TestApproval: Approving { func approve(_ r: String) async throws { NSLog("APPROVE \(r)"); try await Task.sleep(for: .seconds(1)) }; func cancel() {} }' >> "$W/src/apps/mac/Sources/FreeUse/App.swift"
make -C "$W/src" app 2>&1 | grep error; rm -rf .build/app; cp -R "$W/src/.build/app" .build/app
open /Applications/FreeUse.app; sleep 1; D key 13 cmd; sleep 1; D front; echo "policy after closing (1 is accessory): $(D policy $APP)"
node bin/freeuse.mjs app --config "$CFG"; sleep 4; echo "back in the menu bar: policy $(D policy $APP), front $(D front)"; D windows $APP
.build/FreeUse.app/Contents/MacOS/open-computer-use doctor --json
open /Applications/FreeUse.app; sleep 2; open /Applications/FreeUse.app; sleep 1; echo "processes: $(pgrep -f /Applications/FreeUse.app | wc -l), engines: $(pgrep -f 'open-computer-use mcp' | wc -l)"; D windows $APP; D front
D press $APP Resume; sleep 0.5; shot resuming 0; sleep 2; paused
echo "== switches"; D press $APP Browser; sleep 1; paused; D press $APP Browser; sleep 0.4; shot browser-waits 0; sleep 2; paused
echo "== apps by keyboard"; D key 19 cmd; sleep 1; shot apps 0; D tree $APP | cut -c1-200; D press $APP Notes Remove; sleep 1; paused
D press $APP "Add App"; sleep 3; shot picker 0; D type calc; sleep 1; shot picker-search 0; D tree $APP | cut -c1-150 | head -60; D press $APP "Allow Calculator"; sleep 2; paused; shot picker-allowed 0; D press $APP Done; sleep 1
echo "== drop from the Finder"; open -R /System/Applications/Books.app; sleep 3; osascript -e 'tell app "Finder" to set bounds of front window to {20, 60, 400, 500}' 2>&1; sleep 2; F=$(D frame com.apple.finder Books); echo "Books at $F"; D click 250 75; sleep 0.5; shot finder 0
set -- $F; D drag $(($1+$3/2)) $(($2+$4/2)) 800 450 "$OUT/drop.png"; sleep 3; paused; shot dropped 0
for a in /System/Applications/Books.app /System/Applications/Utilities/Terminal.app; do D source $a & sleep 1.5; D drag 92 768 900 500 "$OUT/drop-$(basename $a .app).png"; sleep 2.5; paused; done; shot dropped-2 0
echo "== settings"; open /Applications/FreeUse.app; sleep 1; D key 43 cmd; sleep 1; shot settings 0; D tree $APP | cut -c1-200; D press $APP "Show the agent’s cursor"; sleep 1; D press $APP "Agent Display"; sleep 2; paused
echo "== menu"; D status $APP; D click 1352 15; sleep 1; D layers; shot menu 0; D menu $APP; D key 53; sleep 1; D status $APP press & sleep 2; shot menu-by-press 0; D layers; D choose $APP "For 15 Minutes"; sleep 1; paused; D click 1352 15; sleep 1; shot menu-paused 0; D choose $APP "Resume"; sleep 2; paused; D key 53; open -a TextEdit; sleep 2; D click 1352 15; sleep 1; shot menu-other-app 0; D menu $APP; D key 53; open /Applications/FreeUse.app; sleep 1
echo "== dark"; osascript -e 'tell app "System Events" to tell appearance preferences to set dark mode to true'; sleep 1; D key 18 cmd; shot home-dark 2; D key 19 cmd; shot apps-dark 1; D click 1353 14; shot menu-dark 1.5; D key 53; osascript -e 'tell app "System Events" to tell appearance preferences to set dark mode to false'
echo "== server"; launchctl bootout gui/$(id -u)/dev.fezco.freeuse.test; D key 18 cmd; shot stopped 5; D press $APP "Start FreeUse"; sleep 6; shot started 0; D tree $APP | cut -c1-120 | head -8
echo "== settings file broken"; cp "$CFG" "$W/good"; echo '{' > "$CFG"; shot broken 5; cp "$W/good" "$CFG"; sleep 4; D tree $APP | cut -c1-120 | head -5
echo "== login item"; launchctl print gui/$(id -u) | grep -i fezcodev; defaults read $APP
echo "== without the icon"; D key 43 cmd; sleep 1; D press $APP "Show in the menu bar"; sleep 1; shot no-icon 0; D key 13 cmd; sleep 2; echo "processes: $(pgrep -f /Applications/FreeUse.app | wc -l), helper: $(pgrep -f app-helper | wc -l)"; open /Applications/FreeUse.app; sleep 3; D windows $APP; launchctl print gui/$(id -u) | grep -i fezcodev; defaults read $APP
echo "== cost at rest"; A=$(pgrep -f /Applications/FreeUse.app); H=$(pgrep -f app-helper); ps -o time=,rss= -p $A,$H; sleep 30; ps -o time=,rss= -p $A,$H; D key 43 cmd; D press $APP "Show in the menu bar"; sleep 1; D key 13 cmd; sleep 2; ps -o time=,rss= -p $A,$H; sleep 30; ps -o time=,rss= -p $A,$H
ls -t ~/Library/Logs/DiagnosticReports | head -5
