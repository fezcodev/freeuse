set -x
W=$RUNNER_TEMP/app; OUT=$PWD/shots; mkdir -p "$W" "$OUT"; sw_vers; xcrun swift --version
clang -fobjc-arc -framework AppKit -o "$W/display" .github/tmp-app/display.m || exit 1
A=$W/FreeUse.app; mkdir -p "$A/Contents/MacOS" "$A/Contents/Resources"
xcrun swiftc -O -swift-version 5 -default-isolation MainActor -parse-as-library -target arm64-apple-macosx14.0 -o "$A/Contents/MacOS/FreeUse" apps/mac/Sources/*.swift 2>&1 | grep -E "error|warning: var" -A4
[ -x "$A/Contents/MacOS/FreeUse" ] || { echo "did not compile"; exit 1; }
"$A/Contents/MacOS/FreeUse" --iconset "$W/FreeUse.iconset"; iconutil -c icns -o "$A/Contents/Resources/FreeUse.icns" "$W/FreeUse.iconset"
cp "$W/FreeUse.iconset/icon_512x512@2x.png" "$OUT/icon.png"
cat > "$A/Contents/Info.plist" <<'P'
<plist version="1.0"><dict><key>CFBundleIdentifier</key><string>com.fezcodev.freeuse</string><key>CFBundleName</key><string>FreeUse</string><key>CFBundleExecutable</key><string>FreeUse</string><key>CFBundleIconFile</key><string>FreeUse</string><key>CFBundlePackageType</key><string>APPL</string><key>CFBundleShortVersionString</key><string>0.1.0</string><key>LSMinimumSystemVersion</key><string>14.0</string><key>NSHighResolutionCapable</key><true/></dict></plist>
P
codesign --force --sign - "$A"
"$W/display" > "$W/display.txt" & sleep 7; cat "$W/display.txt"
defaults write com.apple.dock autohide -bool true; killall Dock; sleep 2
open -n "$A" --args "$OUT"
set +x
for _ in $(seq 1500); do
  for r in "$OUT"/*.req; do [ -e "$r" ] || continue; b=${r%.req}; case $b in *film*) R=$(cat "$r"); rm "$r"; screencapture -x -v -V 11 -R"$R" "$b.mov"; touch "$b.png"; continue;; esac; screencapture -x -R"$(cat "$r")" "$b.part.png" && mv "$b.part.png" "$b.png"; rm -f "$r"; done
  [ -e "$OUT/finished" ] && break
  pgrep -xq FreeUse || { echo "app is gone"; ls -t ~/Library/Logs/DiagnosticReports | head; cat $(ls -t ~/Library/Logs/DiagnosticReports/FreeUse* | head -1) | head -80; break; }
  sleep 0.1
done
bash .github/tmp-app/structure.sh "$A" "$OUT" > "$OUT/structure.txt" 2>&1; cat "$OUT/structure.txt"; rm -f "$OUT"/*.tiff "$OUT"/*.req; ls -la "$OUT"; sips -g pixelWidth "$OUT/home-light.png"
kill %1; true
