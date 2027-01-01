#!/usr/bin/env bash
# Puts the parts that use apps on a locked Mac into the built engine, and signs everything with one Apple
# certificate. Installs nothing. Called by "make desktop LOCKED_USE=1 CODESIGN_IDENTITY=…".
set -euo pipefail
app=$(cd "$1" && pwd) identity=$2
[ "$identity" != - ] || { echo 'LOCKED_USE=1 needs CODESIGN_IDENTITY, the name of a certificate from Apple in your keychain.' >&2; exit 1; }
cd "$(dirname "$0")/.."
tmp=$(mktemp -d); trap 'rm -rf "$tmp"' EXIT
base=com.fezcodev.freeuse.locked-use
target=$(uname -m)-apple-macos14.0

# The team stands in the certificate. The parts accept only each other's team.
cp /usr/bin/true "$tmp/probe"
codesign --force --sign "$identity" "$tmp/probe"
codesign -d --extract-certificates="$tmp/cert" "$tmp/probe" 2>/dev/null
team=$(/usr/bin/openssl x509 -inform der -in "$tmp/cert0" -noout -subject -nameopt multiline | sed -n 's/^ *organizationalUnitName *= *//p')
[[ $team =~ ^[A-Z0-9]{10}$ ]] || { echo "\"$identity\" is not a certificate from Apple with a team." >&2; exit 1; }

# The rule names the team and not the certificate, so that the macOS permissions outlast its yearly renewal.
sign() { # file, identifier, more options for codesign
  local file=$1 id=$2; shift 2
  codesign --force --options runtime,library --timestamp --identifier "$id" --sign "$identity" \
    --requirements "=designated => identifier \"$id\" and anchor apple generic and certificate leaf[subject.OU] = \"$team\"" "$@" "$file"
}

parts=$app/Contents/Resources/LockedUse
guardian="$parts/FreeUse Guardian.app"
plugin=$parts/FreeUseLockAuth.bundle
rm -rf "$parts"
mkdir -p "$guardian/Contents/MacOS" "$guardian/Contents/Resources" "$plugin/Contents/MacOS"
for product in OCULockService OCULockInstaller OCUGuardian; do swift build -c release --product "$product"; done
built=$(swift build -c release --show-bin-path)
cp "$built/OCULockService" "$built/OCULockInstaller" "$parts/"
cp "$built/OCUGuardian" "$guardian/Contents/MacOS/"
[ ! -f "$app/Contents/Resources/FreeUse.icns" ] || cp "$app/Contents/Resources/FreeUse.icns" "$guardian/Contents/Resources/"

auth=experiments/LockedUse/AuthorizationPlugin
xcrun swiftc -parse-as-library -emit-object -target "$target" -module-name FreeUseTaskVerifier "$auth/TaskVerifier.swift" -o "$tmp/verifier.o"
xcrun clang -target "$target" -fobjc-arc -std=gnu11 -Wall -Wextra -Werror -fvisibility=hidden "-DOCU_SIGNING_TEAM=\"$team\"" \
  -I packages/LockedUseNative/include -c "$auth/RemotePlugin.m" -o "$tmp/plugin.o"
xcrun clang -target "$target" -std=gnu11 -Wall -Wextra -Werror -I packages/LockedUseNative/include -c packages/LockedUseNative/PeerIdentity.c -o "$tmp/peer.o"
xcrun swiftc -emit-library -Xlinker -bundle -target "$target" -framework Security -framework Foundation -lbsm \
  "$tmp/plugin.o" "$tmp/peer.o" "$tmp/verifier.o" -o "$plugin/Contents/MacOS/FreeUseLockAuth"

# "freeuse locked-use status" compares the installed version with this one.
version=1.1.6-$(find experiments/LockedUse packages/LockedUseNative packages/OpenComputerUseKit/Sources -name '*.h' -o -name '*.[cm]' -o -name '*LockedUse*.swift' -o -path '*/LockedUse/*.swift' \
  | LC_ALL=C sort | xargs shasum -a 256 | shasum -a 256 | cut -c1-12)
plist() { # bundle, identifier, executable, package type
  plutil -create xml1 "$1/Contents/Info.plist"
  plutil -insert CFBundleIdentifier -string "$2" "$1/Contents/Info.plist"
  plutil -insert CFBundleExecutable -string "$3" "$1/Contents/Info.plist"
  plutil -insert CFBundlePackageType -string "$4" "$1/Contents/Info.plist"
  plutil -insert CFBundleVersion -string 1 "$1/Contents/Info.plist"
  plutil -insert CFBundleShortVersionString -string "$version" "$1/Contents/Info.plist"
}
plist "$plugin" $base.authorization FreeUseLockAuth BNDL
plist "$guardian" $base.guardian OCUGuardian APPL
plutil -insert CFBundleName -string 'FreeUse Guardian' "$guardian/Contents/Info.plist"
[ ! -f "$guardian/Contents/Resources/FreeUse.icns" ] || plutil -insert CFBundleIconFile -string FreeUse "$guardian/Contents/Info.plist"
plutil -insert LSUIElement -bool true "$guardian/Contents/Info.plist"
plutil -insert NSInputMonitoringUsageDescription -string 'Locks the Mac again as soon as someone uses the mouse or keyboard.' "$guardian/Contents/Info.plist"

sign "$parts/OCULockService" $base.broker
sign "$parts/OCULockInstaller" $base.installer
sign "$plugin" $base.authorization
sign "$guardian" $base.guardian
sign "$app" "$(plutil -extract CFBundleIdentifier raw "$app/Contents/Info.plist")"
codesign --verify --strict --deep "$app"

# The plug-in opens the lock screen only for the service. Its check must accept this certificate, and nothing else.
xcrun clang -std=c11 -Wall -Wextra -Werror -mmacosx-version-min=14.0 -framework Security "$auth/RemotePluginTests.c" -o "$tmp/plugin-test"
"$tmp/plugin-test" "$plugin/Contents/MacOS/FreeUseLockAuth"
xcrun clang -Wall -Wextra -Werror -mmacosx-version-min=14.0 "-DOCU_SIGNING_TEAM=\"$team\"" -c "$auth/TaskVerifierTests.c" -o "$tmp/check.o"
xcrun swiftc -parse-as-library -emit-object -target "$target" -module-name FreeUseTaskVerifierDiagnostics "$auth/TaskVerifierDiagnostics.swift" -o "$tmp/diagnostics.o"
xcrun swiftc -target "$target" "$tmp/check.o" "$tmp/diagnostics.o" "$tmp/verifier.o" -o "$tmp/check"
plutil -create xml1 "$tmp/debug.plist"; plutil -insert 'com\.apple\.security\.get-task-allow' -bool true "$tmp/debug.plist"
check() { # expected result, case, command that signs $tmp/check-<case>
  cp "$tmp/check" "$tmp/check-$2"
  "${@:3}"
  echo "Lock screen plug-in and $2: expected $1"
  "$tmp/check-$2" "$1"
}
check match service sign "$tmp/check-service" $base.broker
check reject wrong-name sign "$tmp/check-wrong-name" $base.wrong
check reject debuggable sign "$tmp/check-debuggable" $base.broker --entitlements "$tmp/debug.plist"
check reject not-hardened codesign --force --identifier $base.broker --sign "$identity" "$tmp/check-not-hardened"
check reject no-certificate codesign --force --options runtime,library --identifier $base.broker --sign - "$tmp/check-no-certificate"
echo "Built with the lock screen parts, version $version, team $team. Nothing is installed."
