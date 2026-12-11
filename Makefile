.PHONY: setup build build-macos build-ios run clean \
	test test-extension test-swift \
	lint lint-extension lint-swift \
	format format-extension format-swift \
	check check-extension check-swift \
	bench bench-capture

# xcode-select may point at the Command Line Tools, which have no xcodebuild.
# CI sets DEVELOPER_DIR to its pinned Xcode; this default covers local use.
export DEVELOPER_DIR ?= /Applications/Xcode.app/Contents/Developer

PROJECT := Oversetter/Oversetter.xcodeproj
DERIVED := build
XCODEBUILD := xcodebuild -project $(PROJECT) -derivedDataPath $(DERIVED) -configuration Debug -quiet
# No signing identity needed: the macOS build is signed ad hoc (Safari then
# needs Develop > Allow Unsigned Extensions); the iOS build is not signed.
ADHOC := CODE_SIGN_IDENTITY=- CODE_SIGN_STYLE=Manual DEVELOPMENT_TEAM=
SWIFT_FORMAT := xcrun swift-format
SWIFT_SOURCES := Oversetter Package.swift tests/swift bench/swift

## Setup — install all dependencies (run once after clone)
setup:
	mise install
	pnpm install
	pnpm exec playwright install webkit

## Build — compile the app and its Safari extension
build: build-macos build-ios

build-macos:
	$(XCODEBUILD) -scheme "Oversetter (macOS)" -destination generic/platform=macOS $(ADHOC) build

build-ios:
	$(XCODEBUILD) -scheme "Oversetter (iOS)" -destination generic/platform=iOS CODE_SIGNING_ALLOWED=NO build

## Run — build and launch the macOS app, which registers the extension with Safari
run: build-macos
	open "$(DERIVED)/Build/Products/Debug/Oversetter.app"

## Test — the extension's scripts in WebKit (Playwright), Packer with swift test
test: test-extension test-swift

test-extension:
	pnpm test

test-swift:
	xcrun swift test

## Lint
lint: lint-extension lint-swift

lint-extension:
	pnpm lint

lint-swift:
	$(SWIFT_FORMAT) lint --strict --recursive $(SWIFT_SOURCES)

## Format — auto-format all code
format: format-extension format-swift

format-extension:
	pnpm format

format-swift:
	$(SWIFT_FORMAT) format --in-place --recursive $(SWIFT_SOURCES)

## Check — verify formatting and linting, run the tests, then build both platforms
check: check-extension check-swift

check-extension: lint-extension test-extension
	pnpm format:check

check-swift: lint-swift test-swift build

## Bench — batching strategies with the real model (#6). Local only: the capture
## loads real pages, and the bench needs Apple Intelligence. See bench/swift/main.swift
bench-capture:
	pnpm exec playwright test --config bench/playwright.config.js

# A debug build: the bench imports Core with @testable.
bench:
	xcrun swift run Bench $(ARGS)

## Clean — remove this checkout's build products
clean:
	rm -rf $(DERIVED) .build test-results
