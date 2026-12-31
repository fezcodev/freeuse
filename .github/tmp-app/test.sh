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
PW=Test1234; sudo dscl . -passwd /Users/runner $PW; echo "password set: $?"
tcc() { sudo sqlite3 "/Library/Application Support/com.apple.TCC/TCC.db" "select service,client,auth_value from access where client like '%freeuse%'"; }
dialog() { for i in com.apple.SecurityAgent com.apple.LocalAuthentication.UIAgent com.apple.coreservices.uiagent com.apple.UserNotificationCenter com.apple.accessibility.universalAccessAuthWarn; do D windows $i 2>/dev/null | grep -q layer && { echo "dialog of $i"; D tree $i | cut -c1-200 | head -40; }; done; }
sign_in() { sleep 2; shot "$1-password" 0; dialog; D type "$PW"; sleep 0.5; D key 36; sleep 3; }
tile() { D windows $APP | awk '/layer 3/{print $3+260, $4+68}'; }
echo "== guide"; tcc; D press $APP "Allow Control apps"; sleep 7; tcc; shot guide-1 0
set -- $(tile); echo "tile at $*"; D drag $1 $2 900 560 "$OUT/guide-1-drag.png"; sleep 1; shot guide-1-dropped 0; D front; sign_in guide-1; shot guide-1-after 1; tcc; D windows $APP; D front
echo "== second"; sleep 3; tcc; shot guide-2 0; set -- $(tile); echo "tile at $*"; D drag $1 $2 900 500 "$OUT/guide-2-drag.png"; sleep 1; shot guide-2-dropped 0; sign_in guide-2; shot guide-2-after 2; tcc; D windows $APP; D front; dialog
D tree $APP | cut -c1-160
.build/FreeUse.app/Contents/MacOS/open-computer-use doctor --json
