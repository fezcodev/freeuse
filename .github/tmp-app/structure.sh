# Do the engine's permissions survive a rebuild of the app around it?
APP=$1; W=$RUNNER_TEMP/structure; mkdir -p "$W"; ID=com.fezcodev.freeuse.open-computer-use
DB="/Library/Application Support/com.apple.TCC/TCC.db"
OLD=$W/old/FreeUse.app; mkdir -p "$OLD/Contents/MacOS" "$OLD/Contents/Resources"
xcrun swiftc -o "$OLD/Contents/MacOS/open-computer-use" .github/tmp-app/engine.swift || exit 1
cp "$APP/Contents/Resources/FreeUse.icns" "$OLD/Contents/Resources/"
cp engines/desktop/apps/OpenComputerUse/FreeUse-Info.plist "$OLD/Contents/Info.plist"
plutil -insert CFBundleIconFile -string FreeUse "$OLD/Contents/Info.plist"
codesign --force --sign - "$OLD"
hash() { codesign -dvvv "$1" 2>&1 | grep ^CDHash=; }
grant() {
  codesign -d -r- "$1" 2>/dev/null | sed -E 's/^#? ?designated => //' > "$W/r"; csreq -r "$W/r" -b "$W/r.bin"; echo "allowed for: $(cat "$W/r")"
  for s in kTCCServiceAccessibility kTCCServiceScreenCapture; do
    sudo sqlite3 "$DB" "insert or replace into access (service,client,client_type,auth_value,auth_reason,auth_version,csreq,indirect_object_identifier_type,indirect_object_identifier,flags,last_modified) values ('$s','$ID',0,2,4,1,X'$(xxd -p "$W/r.bin" | tr -d '\n')',0,'UNUSED',0,strftime('%s','now'))"
  done
  sudo killall tccd 2>/dev/null; sleep 1
}
cat > "$W/run.cjs" <<'J'
const { spawnSync } = require('child_process'), fs = require('fs'); const [o, e] = process.argv.slice(2);
const r = spawnSync(e, [], { encoding: 'utf8', timeout: 15000 }); fs.writeFileSync(o + '.t', (r.stdout + r.stderr).trim() + (r.error ?? '')); fs.renameSync(o + '.t', o);
J
cp "$(command -v node)" "$W/node"; codesign -f -s - "$W/node" 2>/dev/null
ask() { # as on a Mac: launchd starts node, node starts the engine
  local o=$W/o.$RANDOM; python3 - "$W/a.plist" "$W/node" "$W/run.cjs" "$o" "$2/Contents/MacOS/open-computer-use" <<'P'
import plistlib,sys
plistlib.dump({"Label":"tmp.app","ProgramArguments":sys.argv[2:],"RunAtLoad":True,"ProcessType":"Interactive"},open(sys.argv[1],"wb"))
P
  launchctl bootstrap gui/$(id -u) "$W/a.plist"; for _ in $(seq 40); do [ -f "$o" ] && break; sleep 0.5; done; launchctl bootout gui/$(id -u)/tmp.app 2>/dev/null
  echo "RESULT $1: $(cat "$o")"
}
cp -R "$OLD" "$W/ungranted.app"
ask "1 not allowed yet" "$OLD"
grant "$OLD"; hash "$OLD"
ask "2 engine alone, as today" "$OLD"
SUPPORT="$HOME/Library/Application Support/FreeUse"; mkdir -p "$SUPPORT"; ditto "$OLD" "$SUPPORT/FreeUse.app"; rm -rf "$W/old"; IN=$SUPPORT/FreeUse.app
hash "$IN"
ask "3 same engine moved to the support folder" "$IN"
hash "$APP"; plutil -replace CFBundleVersion -string 2 "$APP/Contents/Info.plist"; codesign --force --sign - "$APP"; hash "$APP"
ask "4 window app changed and signed again" "$IN"
rm -rf /Applications/FreeUse.app; cp -R "$APP" /Applications/FreeUse.app
/Applications/FreeUse.app/Contents/MacOS/FreeUse --ask "$IN/Contents/MacOS/open-computer-use" > "$W/from-app" 2>&1; echo "RESULT 5 the window app asks the engine: $(cat "$W/from-app")"
LS=/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister
$LS -f "$IN"; pkill -x UserNotificationCenter; pkill -x "System Settings"; sleep 1
open "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility"; sleep 10; screencapture -x "$2/list-accessibility.png"
open "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture"; sleep 6; screencapture -x "$2/list-screen.png"; pkill -x "System Settings"
# With an engine of the same name at work: does a normal open show the window app, and only one of it?
open /Applications/FreeUse.app; sleep 2; open /Applications/FreeUse.app; sleep 2; echo "RESULT 6 window apps after opening twice: $(pgrep -f /Applications/FreeUse.app/Contents/MacOS/FreeUse | wc -l)"; pkill -f /Applications/FreeUse.app
mdfind "kMDItemFSName == 'FreeUse.app'" | sed 's/^/Spotlight finds: /'
plutil -replace CFBundleVersion -string 9 "$IN/Contents/Info.plist"; codesign --force --sign - "$IN"
ask "7 engine itself rebuilt" "$IN"
