OUT := $(CURDIR)/.build
OS := $(shell uname -s)
# macOS keeps one screen capture client per bare executable, so two sessions would block each other.
# From an app folder, each process is a client of its own.
APP := .build/FreeUse.app
# The app with the window and the menu bar icon. It holds no permissions, so it can change at any time.
WINDOW := .build/app/FreeUse.app

# Name of a code signing certificate in your keychain, also a self-made one. macOS ties an app's permissions
# to its signature: with one certificate they outlast a rebuild, with the ad hoc default they do not.
CODESIGN_IDENTITY ?= -

# 1 adds the parts that can use apps on a locked Mac. They need an Apple certificate as CODESIGN_IDENTITY, and do
# nothing until someone installs them at the Mac with "freeuse locked-use enable" or in the FreeUse app.
LOCKED_USE ?= 0

# A program whose signing failed must not count as built.
.DELETE_ON_ERROR:
.PHONY: build browser desktop app icon test-native
build: browser desktop

browser:
	go build -C engines/browser -mod=readonly -trimpath -o "$(OUT)/open-browser-use" ./cmd/open-browser-use

ifeq ($(OS),Darwin)
build: app
# Only a changed engine is built again, because macOS then asks for its permissions again.
ENGINE := $(APP)/Contents/MacOS/open-computer-use
NEXT := .build/next/FreeUse.app
desktop: $(ENGINE)
ifeq ($(LOCKED_USE),1)
$(ENGINE): $(shell find engines/desktop/experiments/LockedUse engines/desktop/scripts/locked-use.sh -type f -not -name '.*')
# An engine that was built without these parts counts as old.
ifeq ($(wildcard $(APP)/Contents/Resources/LockedUse),)
$(ENGINE): FORCE
FORCE:
endif
endif
$(ENGINE): $(shell find engines/desktop/Package.swift engines/desktop/Package.resolved engines/desktop/packages engines/desktop/apps/OpenComputerUse apps/mac/FreeUse.icns -type f -not -path '*/Tests/*' -not -name '.*')
	swift build --package-path engines/desktop -c release --product OpenComputerUse
# Built and signed beside the old one. macOS can take away the permissions as soon as an unsigned engine asks for
# them, and the FreeUse app starts the engine every few seconds.
	rm -rf "$(NEXT)"
	mkdir -p "$(NEXT)/Contents/MacOS" "$(NEXT)/Contents/Resources"
	cp engines/desktop/apps/OpenComputerUse/FreeUse-Info.plist "$(NEXT)/Contents/Info.plist"
	cp apps/mac/FreeUse.icns "$(NEXT)/Contents/Resources/"
	cp "$$(swift build --package-path engines/desktop -c release --show-bin-path)/OpenComputerUse" "$(NEXT)/Contents/MacOS/open-computer-use"
ifeq ($(LOCKED_USE),1)
	engines/desktop/scripts/locked-use.sh "$(NEXT)" "$(CODESIGN_IDENTITY)"
else
	codesign --force --sign "$(CODESIGN_IDENTITY)" "$(NEXT)"
endif
	rm -rf "$(APP)" "$(OUT)/open-computer-use"
	mv "$(NEXT)" "$(APP)"
	rmdir "$(dir $(NEXT))"

app:
	rm -rf "$(WINDOW)"
	mkdir -p "$(WINDOW)/Contents/MacOS" "$(WINDOW)/Contents/Resources"
	cp apps/mac/Info.plist "$(WINDOW)/Contents/Info.plist"
	plutil -replace CFBundleShortVersionString -string "$$(node -p 'require("./package.json").version')" "$(WINDOW)/Contents/Info.plist"
	cp apps/mac/FreeUse.icns "$(WINDOW)/Contents/Resources/"
# Not `swift build`: it marks the program as built for macOS 14, which then draws the toolbar in its old style.
	xcrun swiftc -O -whole-module-optimization -swift-version 5 -default-isolation MainActor -parse-as-library -module-name FreeUse \
		-target "$$(uname -m)-apple-macosx14.0" -o "$(WINDOW)/Contents/MacOS/FreeUse" apps/mac/Sources/FreeUse/*.swift
	codesign --force --sign "$(CODESIGN_IDENTITY)" "$(WINDOW)"

# Draws apps/mac/FreeUse.icns anew from Brand.swift. A new icon means a new build of the engine too.
icon:
	mkdir -p "$(OUT)/FreeUse.iconset"
	xcrun swiftc -swift-version 5 -default-isolation MainActor -o "$(OUT)/draw-icon" apps/mac/Sources/FreeUse/Brand.swift apps/mac/icon/main.swift
	"$(OUT)/draw-icon" "$(OUT)/FreeUse.iconset"
	iconutil -c icns -o apps/mac/FreeUse.icns "$(OUT)/FreeUse.iconset"
else ifeq ($(OS),Linux)
desktop:
	go build -C engines/desktop/apps/OpenComputerUseLinux -mod=readonly -trimpath -o "$(OUT)/open-computer-use" .
else
desktop:
	@echo 'Desktop source builds require macOS or Linux.' >&2; exit 1
endif

test-native:
	go test -C engines/browser -mod=readonly ./...
ifeq ($(OS),Linux)
	go test -C engines/desktop/apps/OpenComputerUseLinux -mod=readonly ./...
	python3 -m unittest discover -s engines/desktop/apps/OpenComputerUseLinux -p runtime_test.py
endif
