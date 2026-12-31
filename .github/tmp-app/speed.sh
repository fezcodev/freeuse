W=$RUNNER_TEMP/s; mkdir -p "$W"; sw_vers; sysctl -n machdep.cpu.brand_string hw.ncpu; ls -d /Applications/Xcode*
git worktree add -q "$W/before" origin/main
make -C "$W/before" browser desktop > "$W/b.txt" 2>&1 || tail -20 "$W/b.txt"
make browser desktop > "$W/a.txt" 2>&1 || tail -20 "$W/a.txt"
for s in kTCCServiceAccessibility kTCCServiceScreenCapture; do sudo sqlite3 "/Library/Application Support/com.apple.TCC/TCC.db" "insert or replace into access (service, client, client_type, auth_value, auth_reason, auth_version, flags) values ('$s', 'com.fezcodev.freeuse.open-computer-use', 0, 2, 4, 1, 0)"; done
openssl rand -hex 32 > "$W/token"; chmod 600 "$W/token"
# Same builds at other places: one more "before" as a control, "after" without its icon, and "after" with the old engine.
for c in before2 noicon oldengine; do mkdir -p "$W/$c"; done
cp -R "$W/before/." "$W/before2"; rm -rf "$W/before2/engines"
for c in noicon oldengine; do git archive HEAD | tar x -C "$W/$c"; mkdir -p "$W/$c/.build"; done
cp -R .build/open-browser-use .build/FreeUse.app "$W/noicon/.build/"; rm -rf "$W/noicon/.build/FreeUse.app/Contents/Resources"; plutil -remove CFBundleIconFile "$W/noicon/.build/FreeUse.app/Contents/Info.plist"; codesign --force --sign - "$W/noicon/.build/FreeUse.app"
cp -R "$W/before/.build/open-browser-use" "$W/before/.build/FreeUse.app" "$W/oldengine/.build/"
mkdir "$W/after"; git archive HEAD | tar x -C "$W/after"; mkdir "$W/after/.build"; cp -R .build/open-browser-use .build/FreeUse.app "$W/after/.build/"
for s in before:47001 after:47002 before2:47003 noicon:47004 oldengine:47005; do echo "{\"host\":\"127.0.0.1\",\"port\":${s#*:},\"tokenFile\":\"$W/token\",\"apps\":{\"engine\":\"open-computer-use\",\"allow\":[\"com.apple.TextEdit\"]}}" > "$W/${s%:*}.json"; done
for c in before after before2 noicon oldengine; do node "$W/$c/bin/freeuse.mjs" serve --config "$W/$c.json" > "$W/$c.log" 2>&1 & done
open -a TextEdit "$PWD/README.md"; sleep 5
node .github/tmp-app/sessions.mjs "$W"/{before,after,before2,noicon,oldengine}.json; tail -2 "$W/after.log"
kill $(jobs -p)
