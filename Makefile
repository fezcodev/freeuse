OUT := $(CURDIR)/.build
OS := $(shell uname -s)

.PHONY: build browser desktop test-native
build: browser desktop

browser:
	go build -C engines/browser -mod=readonly -trimpath -o "$(OUT)/open-browser-use" ./cmd/open-browser-use

desktop:
ifeq ($(OS),Darwin)
	swift build --package-path engines/desktop -c release --product OpenComputerUse
	mkdir -p "$(OUT)"
	cp "$$(swift build --package-path engines/desktop -c release --show-bin-path)/OpenComputerUse" "$(OUT)/open-computer-use"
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
