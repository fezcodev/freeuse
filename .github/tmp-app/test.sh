W=$RUNNER_TEMP/w; OUT=$PWD/shots; mkdir -p "$W" "$OUT"; sw_vers; xcrun swift --version 2>&1; xcrun --show-sdk-version
grep -n -B2 -A12 "ImageVisibility" "$(xcrun --show-sdk-path)/System/Library/Frameworks/AppKit.framework/Headers/NSMenuItem.h" | head -60
echo "== app"; make app 2>&1 | grep -E "error|warning|Compiling|Build|codesign|\*\*\*" -A3 | head -150
echo "== tests"; swift test --package-path apps/mac 2>&1 | grep -E "error|failed|passed|Executed" | tail -60
