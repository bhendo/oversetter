# Key Facts

Project configuration and important reference information.

## Project Layout

- **`extension/` is the only copy of the web extension.** The Xcode project references its files by relative path (`../../extension/...`), and the build copies them into `Oversetter Extension.appex`. Adding, renaming or removing a file there means editing `Oversetter/Oversetter.xcodeproj/project.xcproj` too
- **`project.xcproj` is Xcode 27's JSON project format**, not `project.pbxproj`. Older Xcodes can't open it. Prefer editing it in Xcode; hand edits must keep it valid JSON
- **Root-level Node tooling** (`package.json`, `node_modules/`, ESLint, Prettier) is not part of the extension bundle; only the files the project references are copied
- **Bundle IDs**: app `com.bhendo.Oversetter`, extension `com.bhendo.Oversetter.Extension`. `background.js` passes the app ID to `sendNativeMessage`, which Safari ignores but requires
- **Deployment target 26.4** on macOS and iOS: the first with `TranslationSession(installedSource:target:preferredStrategy:)` (ADR-001)

## Building

- **Xcode 27.2.** `xcode-select` on the dev Mac points at the Command Line Tools, which have no `xcodebuild`; the Makefile exports `DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer` unless the environment sets one. Run `xcodebuild`/`xcrun` by hand with the same prefix
- **No signing identity needed.** `make build-macos` signs ad hoc (`CODE_SIGN_IDENTITY=- CODE_SIGN_STYLE=Manual DEVELOPMENT_TEAM=`); `make build-ios` builds for `generic/platform=iOS` with `CODE_SIGNING_ALLOWED=NO`. Running the iOS app on a device needs a development team
- **Safari and unsigned extensions**: enable Allow Unsigned Extensions (Safari's Develop settings) to load the ad hoc build. Safari turns it off again when it quits
- **xcodebuild noise on the dev Mac**: every run prints `DVTPlugInLoading`/`CoreDevice` symbol errors and "CoreSimulator is out of date". They don't fail macOS or generic iOS builds; simulators are unavailable until macOS updates CoreSimulator
- **Build products** go to `build/` in each checkout (`-derivedDataPath build`), so worktrees don't share or clobber each other's builds. `make clean` only removes this checkout's `build/`

## Translation Framework

Measured on an M4, macOS 27.2.1 (see `docs/plans/2026-12-04-on-device-translation-design.md`):

- **Only `.highFidelity` does Norwegian.** `.lowLatency` throws `unsupportedSourceLanguage` for `nb`. Check availability with `LanguageAvailability(preferredStrategy: .highFidelity)`, not the default
- **The session init doesn't throw** when the language is missing; the error surfaces at translate time
- **Cost is per sentence** (~0.15 s), and the system serializes sessions: parallel sessions are no faster
- **`translate(_: AttributedString)` keeps custom attributes** on the translated runs; the batch API `translations(from:)` drops them (`attributedTargetText` is nil). The framework splits input on newlines
- **Downloading languages** needs a session from SwiftUI's `.translationTask` (`prepareTranslation()`), so it lives in the containing app (`SetupView.swift`)

## Debugging

- **Native logs**: `Translator` logs to subsystem `com.bhendo.Oversetter.Extension`, category `translate`, one line per batch (units, requests, characters, time, fallbacks). Stream them with `/usr/bin/log stream --predicate 'subsystem == "com.bhendo.Oversetter.Extension"'`; in the Bash tool, plain `log` is a zsh builtin
- **Background page**: Safari's Develop menu ▸ Web Extension Background Content ▸ Oversetter
- **Content script**: the page's own Web Inspector; it runs in an isolated world, and `window.__oversetter` holds its state between toolbar clicks
- **Translation cache**: `browser.storage.session` (memory only, shared by tabs, cleared when Safari quits). Clear it from the background page's console when testing translation changes

## CI

- `.github/workflows/ci.yml` runs on PRs to `main` and pushes to `main`. Extension format and lint run on `ubuntu-latest`; swift-format lint and `make build` run on the `xcode-27` runner
- **Pinned Xcode**: the workflow sets `DEVELOPER_DIR` to `/Applications/Xcode_27.2.app` because the image's default Xcode is older. Bump it with the local Xcode. Use `xcode-27`, not `xcode-27-xlarge`: larger runners are billed even on public repos
- swift-format runs on macOS so CI and local use the same swift-format, the one in the pinned Xcode

## Tests

- No automated tests yet (#2). `make check` is format, lint and both builds. The nrk.no timings came from a WebKit harness that was not committed
