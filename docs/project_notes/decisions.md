# Architectural Decisions

Newest first; number each one after the highest. When a later ADR replaces one, leave its text and add that to its heading: `(YYYY-MM-DD, superseded by ADR-NNN)`.

## Entries

### ADR-004: Keep the model's English when words move across runs (2026-12-11)

**Context:**

- ADR-002 translated a unit again run by run when its runs came back reordered or with a worded run missing. On link-dense pages that took a third of the time and gave the worst English: each link was translated without its sentence ("TINE" → "thaw")
- The discarded answer was complete and read well. The units that cost the most were already alone in their request, and the model is deterministic, so asking again alone gives the same runs (#12, `docs/plans/2026-12-11-fallback-design.md`)

**Decision:**

- `Packer.assemble` writes the answer into the unit's runs in reading order. The pieces that stay in their own run are the ones that leave English in the most worded runs, then keep the most characters in place; every other piece joins the run beside it that is longer in Norwegian
- A unit missing a worded run is accepted if it was alone in its request: the words were merged into another run. In a shared pack they may be in a neighbour, so `Batch` retries the unit alone
- Run by run is only for a unit whose own request fails or has no attributed text
- This replaces the fallback rule in ADR-002; the rest of it stands

**Consequences:**

- Wikipedia's Brunost: 76 s → 48 s, with no run requests instead of 98
- The English always reads as the model wrote it, but a link can hold a neighbour's word, or be empty until the page is switched back to Norwegian. On 171 link-dense units of six other pages, 15 of 1,436 worded runs ended up without words, 6 of them links
- `Packer` doesn't know which runs are links: it goes by length. Telling it would need `content.js` to send more than text

### ADR-003: Merge pull requests with merge commits; main only changes through PRs (2026-12-09)

**Context:**

- The repo adopts skriv's delivery loop (#1), whose ADR-008 settles how PRs land: rebase and squash merges rewrite SHAs, so `git branch -d` and worktree removal stop recognizing merged branches, and nothing marks where one PR ends on `main`
- The repo was private on GitHub's free plan, which refuses rulesets and branch protection (HTTP 403). The rule "never push to main" would have rested on convention alone, and agents push with the maintainer's credentials
- macOS runner minutes count 10x on private repos (about 200 a month on the free plan), and the build needs a macOS runner

**Decision:**

- The repo is public. That allows the ruleset and makes standard runners, macOS included, free
- Merge commits are the only merge method in the repo settings. A merge commit takes the PR title as its subject and the PR body as its message; GitHub deletes the head branch on merge
- Ruleset `Protect main` on the default branch, with no bypass actors: a change needs a pull request merged with a merge commit, and force pushes and deletion are blocked. No approving review is required, since there is one maintainer
- Branches stay linear: rebase onto `origin/main`, never merge `main` into them

**Consequences:**

- `main` holds the same commits as the PR branch, so `git branch -d`, `git branch --merged`, and worktree removal treat merged branches as merged
- `git log --first-parent main` lists one commit per PR, `git revert -m1 <merge>` undoes a whole PR, and `git bisect --first-parent` visits only states that were the tip of `main`
- The merged result is not tested before it lands when `main` moved after the PR's last CI run; CI's push run on `main` catches it afterwards
- Nothing reaches `main` without a PR, project notes and agent work included. Loosening that means editing the ruleset, not adding a bypass
- Everything committed is public: no secrets, no private notes. A global gitleaks pre-commit hook scans each commit

### ADR-002: Translate one block per AttributedString request; pack short blocks (2026-12-09, fallback rule superseded by ADR-004)

**Context:**

- The model's cost is per sentence (~0.15 s), not per character. One request per text node made a news front page take ~44 s, mostly menus and headlines
- A block's text is split across nodes by inline links and formatting; translating nodes separately loses the sentence and its word order
- Joining short items with newlines doesn't help (the framework splits on lines). The batch API, `translations(from:)`, drops attributes (`attributedTargetText` is nil)
- A `translate(_: AttributedString)` request keeps custom attributes on the translated runs

**Decision:**

- A unit is one block's text nodes in order ("runs"). `Packer` (`Oversetter/Shared (Extension)/Core/Packer.swift`) tags each run with `RunKey` (`unit << 16 | run`) and sends one `translate(_:)` per pack
- Units up to 80 characters are packed together, up to 12 units or 300 characters per request, joined by `"; "`. Longer units go alone
- A unit whose runs come back reordered (V2 word order moves words across runs) or with a worded run missing falls back to translating run by run (replaced by ADR-004)
- `Translator` is an actor holding one `.highFidelity` session; batches run one at a time, first come first served, since parallel sessions are no faster

**Consequences:**

- 16 menu labels: 2.3 s → 0.9 s, and labels read better in context ("Personvern" → "Privacy"). nrk.no front page: first English after 1.5 s, all 180 blocks after 15 s
- Neighbours in a pack sometimes bleed into each other ("Strømprisen" → "Streaming price"); `assemble` also strips a separator the model attached to a unit's last run
- A fallback unit loses its sentence context, so it can read worse than its neighbours
- Measurements are from one M4; see `docs/plans/2026-12-04-on-device-translation-design.md`
- #6 measured seven alternatives on four pages, the whole page at once among them (`docs/plans/2026-12-10-batching-strategies-design.md`). None is faster without translating worse, so this batching stays. A request costs ~0.14 s plus ~3.1 ms per character, so packing saves the per-request part and pack size barely matters; one request for the whole page loses most run tags and takes twice as long. Fallbacks and neighbour bleed, not batch sizes, are where time and quality are lost

### ADR-001: Apple Translation framework inside the Safari extension's handler (2026-12-09)

**Context:**

- Safari's own page translation doesn't support Norwegian, and Chrome's translate bar and third-party Safari extensions send page text to a server
- The candidates were Apple's Translation framework behind a Safari web extension (A), Mozilla's Bergamot Wasm with its nb → en model inside the extension (B), and an existing extension pointed at a local LLM server (C); see `docs/plans/2026-12-04-on-device-translation-design.md`
- Measured on an M4 with macOS 27.2.1: the framework translates nb → en, but only through the Apple Intelligence models (`.highFidelity`); `.lowLatency` throws `unsupportedSourceLanguage`. A `TranslationSession(installedSource:target:preferredStrategy:)` works headless, including in the Safari web extension handler process. Quality is LLM-grade

**Decision:**

- Design A. The content script collects units and writes translations back; `background.js` caches and relays with `browser.runtime.sendNativeMessage`; `SafariWebExtensionHandler` translates in the extension process through `Translator`. No relay to the containing app
- The containing app is only setup: whether the Safari extension is on, and downloading the languages, which needs a session from `.translationTask` that the extension process cannot get
- Deployment target 26.4 on macOS and iOS, the first with `preferredStrategy`. Availability is checked with `LanguageAvailability(preferredStrategy: .highFidelity)`
- The toolbar button injects `content.js` with `activeTab` and `scripting`; no host permissions

**Consequences:**

- Requires Apple Intelligence turned on; devices without it get a message from `Translator.setupProblem()` instead of a translation
- Page text never leaves the device. Apple collects usage metrics (bundle ID, language pair), not the text
- Throughput is the model's ~220–240 chars/s and serialized across tabs, so ordering (viewport first) and the `storage.session` cache carry the perceived speed
- iOS builds but is untested on a device
