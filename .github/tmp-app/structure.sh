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
ask "1 not allowed yet" "$OLD"
grant "$OLD"; hash "$OLD"
ask "2 engine alone, as today" "$OLD"
mkdir -p "$APP/Contents/Helpers"; ditto "$OLD" "$APP/Contents/Helpers/FreeUse.app"; IN=$APP/Contents/Helpers/FreeUse.app
codesign --force --sign - "$APP"; codesign --verify --deep --strict -v "$APP"; hash "$IN"; hash "$APP"
mv "$W/old" "$W/gone"
ask "3 same engine moved inside the new app" "$IN"
plutil -replace CFBundleVersion -string 2 "$APP/Contents/Info.plist"; echo "changed" > "$APP/Contents/Resources/window.txt"; codesign --force --sign - "$APP"; hash "$IN"; hash "$APP"
ask "4 app around it rebuilt" "$IN"
cp -R "$APP" "$W/FreeUse2.app"; rm -rf "$APP"; mv "$W/FreeUse2.app" "$APP"
ask "5 whole app replaced by a copy" "$IN"
/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister -f "$APP"
cp -R "$APP" "$W/Changed.app"; C=$W/Changed.app/Contents/Helpers/FreeUse.app
plutil -replace CFBundleVersion -string 9 "$C/Contents/Info.plist"; codesign --force --sign - "$C"; codesign --force --sign - "$W/Changed.app"
ask "6 engine itself rebuilt" "$C"
rm -rf "$W/Changed.app" "$W/gone"

E=$W/elsewhere; mkdir -p "$E"; ditto "$IN" "$E/FreeUse.app"
ask "7 same engine in another folder, not inside an app" "$E/FreeUse.app"
mkdir -p "$E/hidden/Library/Application Support/FreeUse"; ditto "$IN" "$E/hidden/Library/Application Support/FreeUse/FreeUse.app"
ask "8 same engine in a support folder" "$E/hidden/Library/Application Support/FreeUse/FreeUse.app"
for place in Contents/Library/LoginItems Contents/MacOS Contents/Resources; do
  rm -rf "$W/P.app"; cp -R "$APP" "$W/P.app"; mkdir -p "$W/P.app/$place"; mv "$W/P.app/Contents/Helpers/FreeUse.app" "$W/P.app/$place/"; rmdir "$W/P.app/Contents/Helpers"; codesign --force --sign - "$W/P.app"
  ask "9 inside, in $place" "$W/P.app/$place/FreeUse.app"
done
OUTER=com.fezcodev.freeuse
codesign -d -r- "$APP" 2>/dev/null | sed -E 's/^#? ?designated => //' > "$W/r"; csreq -r "$W/r" -b "$W/r.bin"
sudo sqlite3 "$DB" "insert or replace into access (service,client,client_type,auth_value,auth_reason,auth_version,csreq,indirect_object_identifier_type,indirect_object_identifier,flags,last_modified) values ('kTCCServiceScreenCapture','$OUTER',0,2,4,1,X'$(xxd -p "$W/r.bin" | tr -d '\n')',0,'UNUSED',0,strftime('%s','now'))"
sudo killall tccd; sleep 1
ask "10 inside, with the outer app allowed for screenshots too" "$IN"
sudo log show --last 25s --info --debug --predicate 'process == "tccd" AND eventMessage CONTAINS "ScreenCapture"' 2>/dev/null | grep -iE "freeuse|attribution|identifier" | cut -c 1-700 | tail -25
plutil -replace CFBundleVersion -string 3 "$APP/Contents/Info.plist"; codesign --force --sign - "$APP"
ask "11 the same after a rebuild of the outer app" "$IN"
sudo sqlite3 "$DB" "delete from access where client='$OUTER'"
rm -rf "$W/P.app" "$E"
sudo sqlite3 "$DB" "delete from access where client='$ID'"; sudo killall tccd
