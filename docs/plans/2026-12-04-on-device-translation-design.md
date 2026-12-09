# Handoff: on-device Norwegian → English page translation in Safari

> Kept as the design record. It was written before design A was built and is not
> updated: open questions 1 and 2 are answered under Findings, and the decisions
> that followed are in `docs/project_notes/decisions.md` (ADR-001, ADR-002).

Context carried over from a planning chat on 2026-12-04. No design has been chosen and no code exists yet.

## Goal

Translate Norwegian (Bokmål) web pages to English inside Safari without the page text leaving the device. Targets: macOS on a MacBook Air M4 first, iOS on an iPhone 16 Pro Max if feasible.

## What was established

Checked against vendor documentation on 2026-12-04 unless marked otherwise.

- Safari's built-in page translation does not support Norwegian (Apple feature-availability pages for macOS Golden Gate and iOS/iPadOS 27).
- Apple's system-wide translation (selected text) lists Norwegian Bokmål. The Translate app list on the same page does not.
- Chrome's built-in translate bar and the third-party Safari translation extensions all send page text to a server. Safari's own page translation does too, for the languages it supports.
- Firefox 149+ translates Norwegian Bokmål on-device. Its engine is Bergamot (a Marian NMT fork exposed through a Wasm API) with Mozilla's models, roughly 35 MB per language.
- Apple Translation framework:
  - TranslationSession translations are processed on the device. Apple collects usage metrics (bundle ID, language pair) but not the text.
  - `TranslationSession(installedSource:target:)` exists for contexts with no UI. It throws if the languages are not already installed.
  - `TranslationSession(installedSource:target:preferredStrategy:)` is available on iOS/macOS 26.4+. `.highFidelity` uses Apple Intelligence models when the device has them and falls back to `.lowLatency` (the older models).
  - Asking the user to download languages requires a session obtained from `.translationTask` on a SwiftUI view (`prepareTranslation()`).
- Safari web extensions reach their native app extension with `browser.runtime.sendNativeMessage` (needs the `nativeMessaging` permission). The native side is `SafariWebExtensionHandler: NSObject, NSExtensionRequestHandling`.
- Imp Translate (existing App Store extension, iOS + macOS) accepts any OpenAI-compatible endpoint the user configures.

## Findings (2026-12-09, MacBook Air M4, macOS 27.2.1, Xcode 27.2)

- **Q1 answered: yes.** `LanguageAvailability` lists `nb`, and nb → en reports installed. But only the Apple Intelligence models do Norwegian: TranslationSession with `.lowLatency` throws `unsupportedSourceLanguage` for nb; `.highFidelity` works (the default init also works). So design A needs 26.4+ with Apple Intelligence on, and checks `LanguageAvailability(preferredStrategy: .highFidelity)`.
- **Works headless:** `TranslationSession(installedSource:target:preferredStrategy:)` translated from a plain swift script, no UI. The init does not throw; a missing language surfaces at translate time.
- **Speed:** ~240 chars/s (80 Wikipedia paragraphs, 23k chars, ~96 s). First streamed result after ~0.9 s. Four parallel sessions are no faster than one, so the system serializes: viewport-first ordering and small batches matter.
- **Quality** is good (LLM-grade, e.g. "Statens vegvesen" → "the State Road Authority").
- SDK 26.4+ also has `Request(sourceText: AttributedString)` and a `skipsTranslation` attribute: a possible way to translate a whole block with inline links and map runs back to nodes.
- **Design A built:** `extension/` (web extension) + `Oversetter/` (Xcode project from safari-web-extension-converter; Xcode 27 writes `project.xcproj`, a JSON format). macOS build is ad-hoc signed.
- **Q2 answered: yes.** TranslationSession works inside the Safari web extension handler process (tested in Safari on macOS). No relay to the containing app needed.
- **Speed work:**
  - Cost is per sentence (~0.15 s each), not per character. Sending one text node per request made menus and headlines slow (~44 s for a news front page).
  - Newline-joining short items does not help: the framework splits on lines.
  - An AttributedString request keeps custom attributes on the translated runs. So one block (paragraph + inline links) is one request, and each run maps back to its text node. Short blocks are packed up to 12 per request with "; " between them: 16 menu labels 2.3 s → 0.9 s, and labels read better in context ("Personvern" → "Privacy", not "personal protection"). Cost: occasional bleed between neighbours ("Strømprisen" → "Streaming price").
  - `translations(from:)` (the batch API) drops attributes: `attributedTargetText` is nil. Use `translate(_: AttributedString)` per request.
  - When the model moves words across runs (V2 word order), the runs come back out of order; those blocks fall back to run-by-run translation.
  - Result on nrk.no front page (WebKit harness running the real content.js + Translator.swift): first English text after 1.5 s, all 180 blocks (3.3k chars) after 15 s, about the model's ~220 chars/s.
  - `storage.session` caches translations across tabs and pages for the browser session (memory only).

## Open questions (not verified)

1. Does the Translation framework support nb → en at all? The API may follow the Translate app list (no Norwegian) rather than the system-wide list (Norwegian Bokmål). Check:

   ```swift
   import Translation
   let a = LanguageAvailability()
   print(await a.supportedLanguages.map(\.minimalIdentifier))
   print(await a.status(from: .init(identifier: "nb"), to: .init(identifier: "en")))
   ```

   This may need to run inside an app target rather than a bare script.

2. Does TranslationSession work inside the Safari web extension handler process (an app extension)? If not, the handler has to relay to the containing app.
3. Can a Safari extension's background page fetch `http://localhost`, and which origins must Ollama or LM Studio allow for it (CORS)?
4. Are iOS memory limits for extension pages high enough for Bergamot Wasm plus a 35 MB model?

## Candidate designs

### A. Apple Translation framework behind a Safari web extension

- Content script walks the DOM text nodes, batches them, and sends them to the background script.
- Background script relays each batch with `browser.runtime.sendNativeMessage`.
- Swift handler creates `TranslationSession(installedSource: nb, target: en)`, calls `translations(from:)` with a `clientIdentifier` per request so responses map back to nodes, and replies.
- Containing app has one SwiftUI view with `.translationTask` and `prepareTranslation()` to install the languages once.
- Depends on open questions 1 and 2.

### B. Bergamot Wasm inside the extension

- Bundle or download the Bergamot Wasm build and Mozilla's nb → en model, run it in the extension, same content-script plumbing as A.
- No Apple dependency, same code on macOS and iOS.
- Depends on open question 4. Translation quality is classic NMT, below DeepL or Google.

### C. Existing extension pointed at a local model server (macOS only, no code)

- Configure Imp Translate with the OpenAI-compatible endpoint of Ollama or LM Studio running on the Mac.
- Depends on open question 3. An LLM will be much slower than an NMT model on a full page.

## Suggested order

1. Try C. It is a ten-minute test and needs no code.
2. Run the availability check from open question 1.
3. If nb → en is supported, build A. Otherwise build B.

## Content-script notes (shared by A and B)

- Use a TreeWalker over text nodes. Skip script, style, code, pre, textarea, input, and anything contenteditable.
- Translate what is in the viewport first, then the rest.
- Keep the original nodeValue per node so a toggle can restore the page.
- Use a MutationObserver for content that loads later.
- Request host access per site, not for all websites.

## References

- https://www.apple.com/macos/feature-availability/#safari-web-page-translation
- https://www.apple.com/ios/feature-availability/#safari-web-page-translation
- https://developer.apple.com/documentation/translation/translationsession
- https://developer.apple.com/documentation/translation/translationsession/init(installedsource:target:preferredstrategy:)
- https://developer.apple.com/documentation/translation/languageavailability
- https://firefox-source-docs.mozilla.org/toolkit/components/translations/resources/03_bergamot.html
- https://connect.mozilla.org/t5/ideas/firefox-translations-support-norwegian/idi-p/44284
- https://apps.apple.com/app/imp-translate/id6764317525
