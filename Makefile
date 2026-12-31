OUT := $(CURDIR)/.build
OS := $(shell uname -s)
# macOS keeps one screen capture client per bare executable, so two sessions would block each other.
# From an app folder, each process is a client of its own.
APP := $(OUT)/FreeUse.app

# Name of a code signing certificate in your keychain, also a self-made one. macOS ties an app's permissions
# to its signature: with one certificate they outlast a rebuild, with the ad hoc default they do not.
CODESIGN_IDENTITY ?= -

.PHONY: build browser desktop test-native
build: browser desktop

browser:
	go build -C engines/browser -mod=readonly -trimpath -o "$(OUT)/open-browser-use" ./cmd/open-browser-use

desktop:
ifeq ($(OS),Darwin)
	swift build --package-path engines/desktop -c release --product OpenComputerUse
	rm -rf "$(APP)" "$(OUT)/open-computer-use"
	mkdir -p "$(APP)/Contents/MacOS"
	cp engines/desktop/apps/OpenComputerUse/FreeUse-Info.plist "$(APP)/Contents/Info.plist"
	cp "$$(swift build --package-path engines/desktop -c release --show-bin-path)/OpenComputerUse" "$(APP)/Contents/MacOS/open-computer-use"
	codesign --force --sign "$(CODESIGN_IDENTITY)" "$(APP)"
else ifeq ($(OS),Linux)
	go build -C engines/desktop/apps/OpenComputerUseLinux -mod=readonly -trimpath -o "$(OUT)/open-computer-use" .
else
	@echo 'Desktop source builds require macOS or Linux.' >&2; exit 1
endif

test-native:
	go test -C engines/browser -mod=readonly ./...
ifeq ($(OS),Linux)
	go test -C engines/desktop/apps/OpenComputerUseLinux -mod=readonly ./...
	python3 -m unittest discover -s engines/desktop/apps/OpenComputerUseLinux -p runtime_test.py
endif
