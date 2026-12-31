# How System Settings shows the engine inside the app, once it is allowed.
IN=$1/Contents/Helpers/FreeUse.app; ID=com.fezcodev.freeuse.open-computer-use; W=$RUNNER_TEMP
/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister -f "$IN"
codesign -d -r- "$IN" 2>/dev/null | sed -E 's/^#? ?designated => //' > "$W/r"; csreq -r "$W/r" -b "$W/r.bin"
for s in kTCCServiceAccessibility kTCCServiceScreenCapture; do
  sudo sqlite3 "/Library/Application Support/com.apple.TCC/TCC.db" "insert or replace into access (service,client,client_type,auth_value,auth_reason,auth_version,csreq,indirect_object_identifier_type,indirect_object_identifier,flags,last_modified) values ('$s','$ID',0,2,4,1,X'$(xxd -p "$W/r.bin" | tr -d '\n')',0,'UNUSED',0,strftime('%s','now'))"
done
sudo killall tccd; sleep 1; pkill -x "System Settings"; sleep 1
open "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility"; sleep 10; screencapture -x "$2/list-accessibility.png"
open "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture"; sleep 6; screencapture -x "$2/list-screen.png"
