W=$RUNNER_TEMP/s; mkdir -p "$W"; sw_vers; sysctl -n machdep.cpu.brand_string hw.ncpu; ls -d /Applications/Xcode*
git worktree add -q "$W/before" origin/main
make -C "$W/before" browser desktop > "$W/b.txt" 2>&1 || tail -20 "$W/b.txt"
make browser desktop > "$W/a.txt" 2>&1 || tail -20 "$W/a.txt"
echo "== the app with an older Xcode"
for x in /Applications/Xcode_26.0*.app /Applications/Xcode_26.1*.app; do [ -d "$x" ] && [ ! -L "$x" ] && { export DEVELOPER_DIR=$x; xcrun swiftc --version 2>&1 | head -1; xcrun --show-sdk-version; make app 2>&1 | grep -E "error|\*\*\*|valid"; codesign -v .build/app/FreeUse.app && echo built; otool -l .build/app/FreeUse.app/Contents/MacOS/FreeUse | grep -E "minos|sdk"; }; done; unset DEVELOPER_DIR
for s in kTCCServiceAccessibility kTCCServiceScreenCapture; do sudo sqlite3 "/Library/Application Support/com.apple.TCC/TCC.db" "insert or replace into access (service, client, client_type, auth_value, auth_reason, auth_version, flags) values ('$s', 'com.fezcodev.freeuse.open-computer-use', 0, 2, 4, 1, 0)"; done
openssl rand -hex 32 > "$W/token"; chmod 600 "$W/token"
for s in before:47001 after:47002; do echo "{\"host\":\"127.0.0.1\",\"port\":${s#*:},\"tokenFile\":\"$W/token\",\"apps\":{\"engine\":\"open-computer-use\",\"allow\":[\"com.apple.TextEdit\"]}}" > "$W/${s%:*}.json"; done
node "$W/before/bin/freeuse.mjs" serve --config "$W/before.json" > "$W/b.log" 2>&1 & A=$!
node bin/freeuse.mjs serve --config "$W/after.json" > "$W/a.log" 2>&1 & B=$!
open -a TextEdit "$PWD/README.md"; sleep 5
node .github/tmp-app/speed.mjs "$W/before.json" "$W/after.json"; tail -3 "$W/b.log" "$W/a.log"
kill $A $B
