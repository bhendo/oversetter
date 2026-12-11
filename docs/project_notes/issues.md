# Issues / Work Log

## Entries

### 2026-12-11 - #16: Don't put a space before punctuation when writing a translation back

- **Status**: Completed on branch `bug/16-space-before-punctuation` (PR pending review)
- **Description**: The spacing between a unit's nodes is now the translation's own.
  - **`Batch`:** a run translated on its own gets its Norwegian's edge space back, since the model drops it there.
  - **`content.js`:** restores only the whitespace around the whole unit, which `addUnit` trimmed. Nodes inside the unit are written as they come.
  - **Bench:** `shown`, its copy of the old rule, is gone; the side-by-side joins the runs as they are
- **URL**: https://github.com/bhendo/oversetter/issues/16
- **Notes**:
  - **Measured on every multi-run unit:** the bench's four pages plus seven others (three Wikipedia articles, snl.no, nav.no, regjeringen.no, forskning.no; captured with a temporary page list, not committed), 1,171 units in all. Both rules were applied to the same translations. They differ in 73 units, at 106 places, and the old rule's space was wrong at each: before "%", a comma, colon or period, or inside "timber-framed" and "1903–1907". None of them separated two words
  - **More than the issue lists:** Norwegian writes "20 %", often with the space in a node of its own, so "20%" was the most common fix
  - **Run by run with the real model:** no page needed it, so it was forced on snl.no by discarding every pack's answer. 93 of 99 runs with an edge space came back without it, and all were restored
  - **Verified:** `make check`; breaking each of 8 behaviours in `apply` and `withEdgeSpace` fails at least one test
  - **Not done:** the app wasn't tried in Safari

### 2026-12-11 - #18: Translate placeholder text in form fields

- **Status**: Completed on branch `feature/18-translate-placeholders` (PR pending review)
- **Description**: The hint in an `input` or `textarea` ("Søk i Wikipedia") is translated with the page, and the toolbar button switches it back.
  - **Collecting:** `content.js` still skips fields and what is typed in them, but takes their `placeholder` as a unit of its own, in document order with the text around it. `translate="no"`, `notranslate` and editable areas still keep a field as it is.
  - **Changes:** the observer also watches `placeholder`, so fields added later and hints the page changes are translated.
  - **Copies:** a field that starts out with a placeholder we translated gets the first field's Norwegian as its original. Wikipedia does this when its search field is clicked.
- **URL**: https://github.com/bhendo/oversetter/issues/18
- **Notes**:
  - **Found on the live page, not in the tests:** before the last point, clicking Wikipedia's search field sent the English back to the model as Norwegian, and switching to the original left it in English. It has a regression test now
  - **Verified:** `make check`; no.wikipedia.org/wiki/Brunost in the WebKit harness (translated, field clicked, typed in, switched back); the real model on that page's first two batches gives "Search in Wikipedia"; breaking each of 12 behaviours in `content.js` fails at least one test
  - **Left out:** `<option>` labels and the `value` of submit buttons can be what the form submits, so rewriting them can change what the site receives. `title`, `alt` and `aria-label` are attributes too, and aren't translated
  - **Not done:** the app wasn't tried in Safari
  - **Overlaps #16,** which also edits `apply` in `content.js`

### 2026-12-11 - #20: Limit local Playwright runs to 2 workers

- **Status**: Completed on branch `chore/20-limit-playwright-workers` (PR pending review)
- **Description**: Extension test runs no longer make the Mac stutter. `playwright.config.js` uses 2 workers locally instead of Playwright's default (half the cores, 5 on the M4); CI keeps the default. `bench/playwright.config.js`, local only, goes from 12 to 2. `CLAUDE.md` says how to run the tests while iterating: the relevant ones with `-g`, one run at a time across worktrees, no higher `--workers`.
  - **Numbers** (28 tests, one run each, different background load, so approximate): 5 workers 6.8 s, peak CPU 793% of 1000%, worst scheduling delay 70 ms; 2 workers 9.4 s, 551%, 25 ms; no tests running, about 3 ms
- **URL**: https://github.com/bhendo/oversetter/issues/20
- **Notes**:
  - **The trade-off to review:** the bench had 12 workers so a page's three captures loaded side by side and saw the same news. With 2 they were at most 5 s apart in a check run, so a live page can now change between them
  - **Overlapping runs are a rule, not enforced:** two worktrees running at once still use 4 workers
  - **Verified:** `make check`; `make test-extension` reports "28 tests using 2 workers"; with `CI` set the config leaves `workers` undefined; `make bench-capture` passes on all four pages in 27 s

### 2026-12-11 - #12: Make the fallback for units that don't map back cheaper and better

- **Status**: Completed on branch `feature/12-cheaper-fallback` (PR pending review)
- **Description**: A unit whose runs come back reordered or merged keeps the English the model gave it, instead of being translated again run by run (ADR-004, `docs/plans/2026-12-11-fallback-design.md`).
  - **Mapping:** `Packer.assemble` writes the answer into the unit's runs in reading order: pieces stay in their own run where that is possible, and moved words join the longer run beside them. It costs no request.
  - **Retry:** `Batch` gives a unit that lost words in a shared pack, or whose shared pack failed, a request of its own. Run by run is left for a unit whose own request gives no English.
  - **Bench and log:** `Outcome` counts moved and retried units; `make bench` has a column for each and marks moved units ⇄.
  - **Numbers** (`make bench`, same capture): Wikipedia 76.0 s → 47.8 s, run requests 98 → 0; the article 69.0 → 63.1 s, 10 → 0; the other two within noise. No runs untranslated before or after
- **URL**: https://github.com/bhendo/oversetter/issues/12
- **Notes**:
  - **The issue's first idea only helps packed units:** the expensive ones were already alone in their request, and the model gives the same answer twice
  - **The trade-off to review:** a link can hold a neighbour's word or end up empty until the page is switched back. Measured on 171 units of six pages outside the bench (a scratch probe, not committed): 15 of 1,436 worded runs without words, 6 of them links
  - **Fixes #14 too:** moved words can end a unit in any run, so the separator now comes off the last words rather than the last run, which is #14's fix. Its regression test is in
  - **Verified:** `make check`; before and after differ only in the former fallback units and #14's three; breaking each of 11 behaviours in `Packer` and `Batch` fails at least one test
  - **Found, not fixed**, filed as #16: `content.js` gives each node back its Norwegian edge space, which can put a space before a comma: "September 1, 2001 , when". It happened before ("In 2022 , Torghatten" in the article), and two of the moved units on Wikipedia now show it. The rule covers every unit, so changing it needs its own measurement
  - **Not done:** the app wasn't tried in Safari. Words that bleed between packed units are #13

### 2026-12-10 - #6: Measure other batching strategies, including the whole page at once

- **Status**: Completed on branch `feature/6-batching-bench` (PR pending review)
- **Description**: The batching is measured, and stays as it is.
  - **Refactor:** `Packer`'s limits are a `Packer.Limits` value. The per-batch loop (pack → translate → assemble → run-by-run fallback) moved from `Translator.run` to `Core/Batch.swift`, with the model passed in as closures; `Translator` keeps the session, the setup check and the log line. 8 `BatchTests` run the loop with a fake model, so the fallback is tested now; 2 new `Pack` tests cover other limits.
  - **Bench:** `make bench-capture` saves what `content.js` sends on four real pages (the nrk.no front page and an article, Wikipedia's Brunost, Skatteetaten's tax return page) under three content batchings, in the extension tests' harness. `make bench` runs eight strategies through `Batch.translate` with a real session and writes timings, request counts and the English side by side. Local only; captures and results are gitignored.
  - **Findings** (`docs/plans/2026-12-10-batching-strategies-design.md`): every packing variant is within noise (≤ 6%) of today's total time; the whole page in one batch delays the first English to the end; the whole page in one request takes twice as long and loses most run tags; no packing takes 35% longer and mistranslates labels ("Agder" → "Regret"). A request costs ~0.14 s plus 3.1 ms per character. Today's batching stays; ADR-002 gains a consequence bullet, and no default changes.
- **URL**: https://github.com/bhendo/oversetter/issues/6
- **Notes**:
  - **`@testable import` in the bench:** Core's types stay internal to the extension instead of going public for a local tool. The cost: the bench builds in debug only
  - **paragraphs-packed is beyond the issue's list:** added once the cost turned out to be per request, not per sentence. −15–19% on prose pages, but three times the bleed
  - **Found, not fixed**, filed: link-dense paragraphs that fall back run by run cost about a third of Wikipedia's time (#12); packed neighbours bleed today, "Karriere; Forside" → "CareerFront" / "page" (#13); `assemble` leaves the `"; "` separator when a unit ends in a punctuation-only run, "Wayback Machine.; " (#14)
  - **Verified:** `make check`; three full sweeps gave identical English for every unit, with timing drift up to 6%; the capture passes on all four pages
  - **Cost claim corrected:** "~0.15 s per sentence" in `key_facts.md`, `Translator.swift` and `content.js` now gives the measured cost

### 2026-12-10 - #10: Write .claude/settings.json in Claude Code's key order

- **Status**: Completed on branch `chore/10-settings-key-order` (PR pending review)
- **Description**: `enabledPlugins` now comes before `extraKnownMarketplaces`, the order Claude Code writes, so `claude plugin install dev-workflow@bhendo --scope project` no longer leaves a key-order-only diff on each new machine. Same content
- **URL**: https://github.com/bhendo/oversetter/issues/10
- **Notes**: Found installing the plugin after the adoption; the dev-workflow scaffold writes this order since bhendo/claude-plugins#5

### 2026-12-10 - #5: Test background.js in the WebKit harness

- **Status**: Completed on branch `test/5-background-harness` (PR pending review)
- **Description**: The extension tests now run the real `background.js` as well as `content.js`.
  - **Harness:** `background.js` loads in a page of its own, with stubs for `action`, `runtime`, `scripting` and `storage.session`; each test page is a tab. `click()` fires `action.onClicked`, so `scripting.executeScript` injects `content.js`; `runtime.sendMessage` reaches `background.js`'s listener with the tab as sender. The fake translator moved behind `sendNativeMessage`, the handler's contract. `batches` still records what `content.js` sends; `nativeBatches` records what reaches the handler. The 19 content-script tests pass unchanged.
  - **Tests:** 9 in `background.spec.js`. Cache: a unit cached by one tab isn't sent from another; a partial hit sends only the misses and answers in request order; over quota, the cache is cleared and the new entries stored; without `storage.session`, everything is sent. Native messaging: a rejected `sendNativeMessage`, no reply and a reply without translations become `{ error }`. Badges go to the sender's tab, and a page that refuses injection gets "!".
  - **Error check:** a test fails if `background.js` throws or leaves a promise rejection unhandled (WebKit reports both as `pageerror`).
- **URL**: https://github.com/bhendo/oversetter/issues/5
- **Notes**:
  - **Why a separate page for background.js:** it keeps the two scripts' globals apart, as Safari does, and every message crosses Playwright's serialization, so each side gets a copy
  - **`batches` stays at the content.js seam:** recording it at the handler instead would let `background.js`'s cache hide a regression in `content.js`'s own cache. Clearing that cache on re-toggle passed all 19 content tests that way; it fails 3 now
  - **Recorded `answers`:** `content.js` repeats `background.js`'s "No response" check, so the page alone can't show whether `background.js` turned a missing reply into `{ error }`. The fixture records what `background.js` answered
  - **Quota in entries, not bytes:** `background.js` only sees `set()` throw, and a count keeps the test independent of the cache's key format
  - **Mutation check:** breaking each of 13 behaviours in `background.js` (cache hits, sending only misses, answer order, clear on full, retry after clear, the `get` and final `set` catches, both error conversions, the sender's tab, the badge on a failed injection, the badge colour's tab, the native message's `type`) fails at least one test. The suite passed 140 of 140 runs repeated 5 times
  - **Still untested:** `Translator`'s session and fallbacks, `SetupView`, and Safari's own side of the stubbed APIs

### 2026-12-10 - #7: Adopt the dev-workflow plugin

- **Status**: Completed on branch `chore/7-adopt-dev-workflow` (PR pending review)
- **Description**: The delivery loop now comes from the shared [dev-workflow](https://github.com/bhendo/claude-plugins/tree/main/plugins/dev-workflow) plugin instead of a copy in this repo. CLAUDE.md's Git Workflow, Plans and Project Memory System sections became the plugin's managed block (Delivery Workflow, Project Memory), followed by a Workflow Specifics section with this repo's own rules. `.claude/settings.json` enables `dev-workflow@bhendo`, and `.claude/skills/polish-branch` is gone: it's `/dev-workflow:polish-branch` now
- **URL**: https://github.com/bhendo/oversetter/issues/7
- **Notes**:
  - **Install once per machine:** `claude plugin install dev-workflow@bhendo --scope project`. Cloud sessions don't load the plugin; the block in CLAUDE.md carries the rules there
  - **Changing the rules:** change them in the plugin and re-run `/dev-workflow:adopt` here. Edits inside the block get overwritten; this repo's own rules go in Workflow Specifics
  - **GitHub settings** already matched the plugin's merge policy (ADR-003), so nothing changed there

### 2026-12-09 - #2: Test harnesses for Translator.swift and the content script

- **Status**: Completed on branch `test/2-test-harnesses` (PR pending review)
- **Description**: `make test` runs two suites, and `make check` and CI run them too.
  - **Content script:** Playwright in WebKit (`tests/extension/`) injects the real `extension/content.js` into test pages, the way the toolbar button does, with a fake translator in place of background.js and the handler. 19 tests: unit collection (runs, block and `<br>` boundaries, skipped elements, whitespace, duplicates), batching (first batch size, viewport-first order, following the scroll, one batch in flight), writing back (edge whitespace, missing runs), the toolbar toggle and retry after an error, and pages that change.
  - **Swift:** `Packer` and `RunKey` moved from `Translator.swift` to `Core/Packer.swift` (code unchanged; `pack`'s doc comment now says what it does). A root `Package.swift` compiles `Core/` as `OversetterCore` for 23 Swift Testing tests (`tests/swift/`) of pack, source, runs, assemble and hasWords, plus a round trip.
  - **CI:** a `test-extension` job (Ubuntu, `playwright install --with-deps webkit`); `swift test` joins the `lint-swift` job on `xcode-27`.
- **URL**: https://github.com/bhendo/oversetter/issues/2
- **Notes**:
  - **Why a Swift package, not an Xcode test target:** `swift test` needs no scheme, test host or signing, and no hand-written test target in the undocumented `project.xcproj` JSON format. The Xcode targets still compile `Packer.swift` themselves. `Core/` is the boundary, so the package needs no file lists
  - **Why Playwright WebKit, not jsdom or splitting content.js:** batching depends on real layout (`getBoundingClientRect`, computed `display`), which jsdom doesn't do, and injecting the shipped file tests it as Safari runs it, without restructuring it into modules
  - **Mutation check:** breaking each of 12 behaviours in `content.js` (br boundaries, batch size, the one-in-flight guard, restore, whitespace, viewport order, hidden text, dedup, contenteditable, mode checks, mutation pumping, unit restore) fails at least one test; so do the reorder check and separator strip in `Packer`
  - **Pinned, not changed:** `Packer.pack` packs the short units on either side of a long one into one request (`aLongUnitDoesNotSplitTheShortOnesAroundIt`). Its doc comment said "consecutive"; it now describes this behaviour. Whether to change the behaviour is open
  - **Untested:** `Translator`'s session and fallback loop, `background.js`, `SetupView`

### 2026-12-09 - #1: Set up the delivery workflow from skriv

- **Status**: Completed on branch `chore/1-workflow-setup` (PR pending review)
- **Description**: The repo now works the way skriv does.
  - **Process:** `CLAUDE.md` holds the delivery loop (issue, worktree branch, `make check`, polish, PR); `docs/project_notes/` holds the ADRs, key facts, bug log and this log; the `polish-branch` skill is copied from skriv.
  - **Tooling:** `.mise.toml` (node, pnpm), a Makefile (`setup`, `build`, `run`, `lint`, `format`, `check`), Prettier + ESLint for `extension/`, swift-format (from Xcode) for `Oversetter/`. Existing code was reformatted once, in its own commit.
  - **CI:** extension format and lint on Ubuntu; swift-format lint and both builds on the `xcode-27` runner with Xcode 27.2 pinned.
  - **Docs:** `handoff.md` moved to `docs/plans/2026-12-04-on-device-translation-design.md` with its markdown restored; README and MIT license.
- **URL**: https://github.com/bhendo/oversetter/issues/1
- **Notes**:
  - **Repo settings, applied directly (not in the diff):** visibility public; merge commits only, PR title and body as the commit message; head branches deleted on merge; ruleset `Protect main` (PR required, merge method `merge`, no force push or deletion, no bypass). See ADR-003
  - **Why public:** the free plan refuses rulesets and branch protection on private repos, and macOS minutes count 10x there
  - **Formatting choices:** 4-space indentation in both Prettier and swift-format to match the Xcode template and the existing JS, so the reformat only rewrapped lines past 100 columns and fixed indentation in `SetupView.swift`
  - **No tests yet:** filed as #2. `make check` is format, lint and both builds
  - **CI unverified until this PR's first run** (the `xcode-27` label and `/Applications/Xcode_27.2.app` come from the runner image's readme)
