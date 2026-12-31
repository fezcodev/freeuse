W=$RUNNER_TEMP/w; OUT=$PWD/shots; mkdir -p "$W" "$OUT"; sw_vers; xcrun swift --version 2>&1; xcrun --show-sdk-version
grep -n -A12 "ImageVisibility" "$(xcrun --show-sdk-path)/System/Library/Frameworks/AppKit.framework/Headers/NSMenuItem.h" | head -40
clang -fobjc-arc -framework AppKit -o "$W/display" .github/tmp-app/display.m
swiftc -O -o "$W/drive" .github/tmp-app/drive.swift 2>&1 | grep error
make desktop > "$W/engine.txt" 2>&1 & ENGINE=$!
make browser 2>&1 | tail -2
make app 2>&1 | grep -E "error|\*\*\*" -A3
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
echo "== guide"; D press $APP "Allow Control apps"; sleep 3; D windows $APP; shot guide-start 0; shot guide 6; D windows com.apple.systempreferences; D windows $APP; D tree com.apple.systempreferences | cut -c1-170 | tail -45
