# Issues / Work Log

## Entries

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
