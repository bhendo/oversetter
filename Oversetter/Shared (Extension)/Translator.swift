//
//  Translator.swift
//  Shared (Extension)
//
//  Translates "units" of Norwegian text. A unit is one block of a page (a paragraph,
//  a list item, a link label) given as its text nodes in order ("runs"). The result
//  has one string per run, so the content script can write each back into its node.
//
//  Measured on an M4 with the Apple Intelligence (.highFidelity) model:
//  - A request costs ~0.14 s plus ~3 ms per character (#6), so 16 menu labels sent as
//    16 requests (2.3 s) cost far more than one request holding all 16 (0.9 s).
//  - An AttributedString request keeps custom attributes on the translated runs, so a
//    paragraph with inline links translates as one sentence and still maps back.
//  - Parallel sessions are no faster; the system serializes them.
//
//  Packing units into requests, mapping the runs back, the retries and the run-by-run
//  fallback are in Core/ (Batch.swift, Packer.swift); this file holds the session.
//

import Foundation
import Translation
import os

private let log = Logger(subsystem: "com.bhendo.Oversetter.Extension", category: "translate")

let norwegian = Locale.Language(identifier: "nb")
let english = Locale.Language(identifier: "en")

struct TranslatorFailure: Error {
    let message: String
}

/// Owns one nb → en session and runs batches one at a time, first come first served.
actor Translator {
    static let shared = Translator()

    private var session: TranslationSession?
    private var tail: Task<Result<[[String]], TranslatorFailure>, Never>?

    func translate(_ units: [[String]]) async -> Result<[[String]], TranslatorFailure> {
        let previous = tail
        let next = Task {
            _ = await previous?.value
            return await self.run(units)
        }
        tail = next
        return await next.value
    }

    private func run(_ units: [[String]]) async -> Result<[[String]], TranslatorFailure> {
        guard !units.isEmpty else { return .success([]) }

        // Norwegian is only available through the Apple Intelligence models (.highFidelity);
        // the older .lowLatency models report unsupportedSourceLanguage for nb.
        let session =
            self.session
            ?? TranslationSession(
                installedSource: norwegian, target: english, preferredStrategy: .highFidelity)
        self.session = session

        let chars = units.reduce(0) { $0 + $1.reduce(0) { $0 + $1.count } }
        let start = ContinuousClock.now

        // One translate call per pack. translations(from:) would take them all at once,
        // but it drops the attributes (attributedTargetText is nil for every response),
        // and it is no faster.
        let outcome: Batch.Outcome
        var checkedSetup = false
        do throws(TranslatorFailure) {
            outcome = try await Batch.translate(
                units,
                pack: { try await session.translate($0).attributedTargetText },
                run: { try await session.translate($0).targetText },
                failed: { (pack, error) async throws(TranslatorFailure) in
                    log.error(
                        "pack of \(pack.count, privacy: .public) failed: \(String(describing: error), privacy: .public)"
                    )
                    guard !checkedSetup else { return }
                    checkedSetup = true
                    if let setup = await Self.setupProblem() {
                        throw TranslatorFailure(message: setup)
                    }
                })
        } catch {
            self.session = nil
            return .failure(error)
        }

        let elapsed = ContinuousClock.now - start
        log.info(
            "\(units.count, privacy: .public) units, \(outcome.requests, privacy: .public) requests, \(chars, privacy: .public) chars in \(elapsed, privacy: .public); \(outcome.moved.count, privacy: .public) with moved words, \(outcome.retried.count, privacy: .public) retried alone, \(outcome.fallbacks.count, privacy: .public) run-by-run fallbacks, \(outcome.untranslated, privacy: .public) runs untranslated"
        )

        let total = units.reduce(0) { $0 + $1.filter(Packer.hasWords).count }
        if total > 0 && outcome.untranslated == total {
            self.session = nil
            return .failure(
                TranslatorFailure(
                    message: "Translation failed for every piece of text in this batch."))
        }
        return .success(outcome.translations)
    }

    /// A user-facing explanation when the languages are not usable on this device.
    static func setupProblem() async -> String? {
        switch await LanguageAvailability(preferredStrategy: .highFidelity).status(
            from: norwegian, to: english)
        {
        case .installed:
            return nil
        case .supported:
            return "Norwegian is not downloaded yet. Open the Oversetter app and download it."
        case .unsupported:
            return
                "This device cannot translate Norwegian. It needs Apple Intelligence turned on in Settings."
        @unknown default:
            return nil
        }
    }
}
