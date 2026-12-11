# Key Facts

Project configuration and important reference information.

Every fact here is true of the project as it is. Correct or delete one in the change that makes it wrong.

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
- **Cost is per request and per character**: ~0.14 s per request plus ~3.1 ms per character, linear from 50 to 1,100 characters, however many units a request packs (#6). The system serializes sessions: parallel sessions are no faster
- **Long requests lose run tags.** A whole page in one AttributedString (4k–17k characters) comes back fully translated but with tags on only 23–86% of its units, and costs 4–5 ms per character
- **Reordered runs are still a whole translation.** In a paragraph with many links, English word order moves one to three short pieces across runs; the rest stays in place, and nothing is dropped (#12). A worded run that doesn't come back was merged into another, usually the one before it, if the unit was alone in its request; in a shared pack its words may be in another unit, or untagged beside the separator
- **The end of the English isn't always in the last run.** The model folds a final "." into the link before it and attaches the pack separator there, so the last run comes back empty and the separator sits on the run before it. `Packer.assemble` takes the separator off the unit's last words in reading order, whichever run holds them (#14, `stripsASeparatorLeftBeforeAnEmptyLastRun`)
- **Spacing is right in a whole unit, lost in a single run.** In 1,171 units of two or more runs, the English had a space between two runs' words wherever the Norwegian had one. A run sent on its own comes back without its edge space (93 of 99), so `Batch` restores it there and only there (#16)
- **The model is deterministic**: the same request gives the same English every time, so a difference between two bench strategies comes from the strategy, and retrying a request is pointless unless something in it changes
- **`translate(_: AttributedString)` keeps custom attributes** on the translated runs; the batch API `translations(from:)` drops them (`attributedTargetText` is nil). The framework splits input on newlines
- **Downloading languages** needs a session from SwiftUI's `.translationTask` (`prepareTranslation()`), so it lives in the containing app (`SetupView.swift`)

## Content Script

- **A placeholder is a unit of one `Attr` node** (#18). `Attr.nodeValue` reads and writes the attribute as `Text.nodeValue` does the text, so the maps, the cache and the toggle treat both alike. The difference: an `Attr`'s `isConnected` is always false, so ask its `ownerElement` (`isOnPage`)
- **Pages copy what we wrote.** Wikipedia replaces its search field when it is clicked, and gives the new one the old one's placeholder, by then in English. `content.js` remembers which Norwegian each English placeholder came from; without that the English is sent as Norwegian and the toggle can't restore it. Text nodes have no such memory

## Debugging

- **Native logs**: `Translator` logs to subsystem `com.bhendo.Oversetter.Extension`, category `translate`, one line per batch (units, requests, characters, time, units with moved words, retries, fallbacks). Stream them with `/usr/bin/log stream --predicate 'subsystem == "com.bhendo.Oversetter.Extension"'`; in the Bash tool, plain `log` is a zsh builtin
- **Background page**: Safari's Develop menu ▸ Web Extension Background Content ▸ Oversetter
- **Content script**: the page's own Web Inspector; it runs in an isolated world, and `window.__oversetter` holds its state between toolbar clicks
- **Translation cache**: `browser.storage.session` (memory only, shared by tabs, cleared when Safari quits). Clear it from the background page's console when testing translation changes

## CI

- `.github/workflows/ci.yml` runs on PRs to `main` and pushes to `main`. Extension format, lint and tests run on `ubuntu-latest`; swift-format lint, `swift test` and `make build` run on the `xcode-27` runner
- **Pinned Xcode**: the workflow sets `DEVELOPER_DIR` to `/Applications/Xcode_27.2.app` because the image's default Xcode is older. Bump it with the local Xcode. Use `xcode-27`, not `xcode-27-xlarge`: larger runners are billed even on public repos
- swift-format runs on macOS so CI and local use the same swift-format, the one in the pinned Xcode

## Tests

- `make test` runs both suites; `make check` runs them between lint and the builds. In CI, `test-extension` is its own `ubuntu-latest` job; `swift test` runs in the `lint-swift` job on `xcode-27`
- **Extension** (`tests/extension/`, Playwright in WebKit only). `fixtures.js` runs the real `extension/background.js` in a page of its own, with stubs for the APIs it calls, and each test page is a tab. The `oversetter` fixture plays Safari between them: `click()` fires `action.onClicked`, and `background.js`'s `scripting.executeScript` injects `extension/content.js` with `addScriptTag`, again on every click; `runtime.sendMessage` goes to `background.js`'s listener with the tab as sender. A fake native handler sits behind `sendNativeMessage` and translates by upper-casing each run unless a test changes the reply. The fixture records `batches` (what `content.js` sent), `background.js`'s `answers` to them, `nativeBatches` (the cache misses that reached the handler), and each tab's `badges`; `storage.session` is an in-memory fake with a `quota` (in entries) and an `unavailable` switch. A test fails if `background.js` throws or leaves a rejection unhandled. `content.spec.js` covers the content script; `background.spec.js` covers the cache, native errors and badges. The fixture's methods are documented in `fixtures.js`
- **WebKit for Playwright** is a separate download (`pnpm exec playwright install webkit`, part of `make setup`) into `~/Library/Caches/ms-playwright`, shared by worktrees. After bumping `@playwright/test`, run it again; the test run says so if it's missing
- **Swift** (`tests/swift/`, Swift Testing). The root `Package.swift` builds module `OversetterCore` from `Oversetter/Shared (Extension)/Core/` in place, in Swift 5 mode like the Xcode targets. A file added there must need only Foundation, and also goes in `project.xcproj` (the `Core` group). Run by hand with `DEVELOPER_DIR=… xcrun swift test`; build products go to `.build/`
- `Batch` (`Core/Batch.swift`) is the per-batch loop `Translator` runs, with the model passed in; `BatchTests` runs it with a fake model, so the retries and the fallback are covered
- Not covered: `Translator`'s session handling and setup check (need Apple Intelligence), `SetupView`, and Safari's own side of the extension APIs: the stubs follow the WebExtension contract, not Safari's quota sizes, error messages, or the isolated world content scripts run in. These tests use a fake translator and measure no timings; the bench does

## Bench

- **Two steps, local only** (#6). `make bench-capture` loads the real pages listed in `bench/capture.spec.js` in the extension tests' WebKit harness and saves the batches `content.js` sends to `bench/corpus/`, once per content batching (it swaps `content.js`'s batch-size constants in, and fails if one is renamed). `make bench` runs `bench/swift/main.swift`: each strategy's capture through `Batch.translate` with a real `.highFidelity` session, writing `bench/results/summary.md`, `<page>.md` (the English side by side where strategies differ, ⇄ for words moved across runs, ⟲ for fallbacks) and `<page>.json`. Options go in `ARGS`: `--runs N`, `--page NAME`, `--strategy NAME`
- **Corpus and results stay out of git**: third-party text, and the repo is public. Live pages change, so a new capture gives different numbers; compare strategies within one sweep
- **Debug build only**: the bench reaches Core's internal types with `@testable import OversetterCore`, which `-c release` refuses. The model's time dwarfs the loop's
- **Timing**: steady within a sweep (±0.1 s), up to 6% drift between sweeps. A full sweep (8 strategies, 4 pages, ~37k characters) takes about 30 minutes; run nothing heavy alongside it
- **Capture settings** (`bench/playwright.config.js`): `bypassCSP`, since real pages refuse the injected script otherwise, and 2 workers, the local limit for every Playwright run (#20). A page's three batchings load seconds apart, not side by side, so a live page can change between them: capture again if their text differs
