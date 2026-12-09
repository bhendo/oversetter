//
//  Translator.swift
//  Shared (Extension)
//
//  Translates "units" of Norwegian text. A unit is one block of a page (a paragraph,
//  a list item, a link label) given as its text nodes in order ("runs"). The result
//  has one string per run, so the content script can write each back into its node.
//
//  Measured on an M4 with the Apple Intelligence (.highFidelity) model:
//  - Cost is per sentence (~0.15 s each), not per character, so 16 menu labels sent
//    as 16 requests (2.3 s) cost far more than one request holding all 16 (0.9 s).
//  - An AttributedString request keeps custom attributes on the translated runs, so a
//    paragraph with inline links translates as one sentence and still maps back.
//  - Parallel sessions are no faster; the system serializes them.
//
//  Packing units into requests and mapping the runs back is in Core/Packer.swift.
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

        let packs = Packer.pack(units)
        let chars = units.reduce(0) { $0 + $1.reduce(0) { $0 + $1.count } }
        let start = ContinuousClock.now

        // One translate call per pack. translations(from:) would take them all at once,
        // but it drops the attributes (attributedTargetText is nil for every response),
        // and it is no faster.
        var out: [[String]?] = Array(repeating: nil, count: units.count)
        var checkedSetup = false
        for pack in packs {
            do {
                let response = try await session.translate(Packer.source(pack, units))
                guard let text = response.attributedTargetText else { continue }
                let got = Packer.runs(of: text)
                for u in pack { out[u] = Packer.assemble(u, units[u], got) }
            } catch {
                log.error(
                    "pack of \(pack.count, privacy: .public) failed: \(String(describing: error), privacy: .public)"
                )
                if !checkedSetup {
                    checkedSetup = true
                    if let setup = await Self.setupProblem() {
                        self.session = nil
                        return .failure(TranslatorFailure(message: setup))
                    }
                }
            }
        }

        // Units that did not map back (or failed): translate their runs on their own.
        var fallbacks = 0
        var failures = 0
        for u in units.indices where out[u] == nil {
            fallbacks += 1
            var runs: [String] = []
            for src in units[u] {
                if Packer.hasWords(src), let t = try? await session.translate(src).targetText {
                    runs.append(t)
                } else {
                    if Packer.hasWords(src) { failures += 1 }
                    runs.append(src)
                }
            }
            out[u] = runs
        }

        let elapsed = ContinuousClock.now - start
        log.info(
            "\(units.count, privacy: .public) units, \(packs.count, privacy: .public) requests, \(chars, privacy: .public) chars in \(elapsed, privacy: .public); \(fallbacks, privacy: .public) run-by-run fallbacks, \(failures, privacy: .public) runs untranslated"
        )

        let total = units.reduce(0) { $0 + $1.filter(Packer.hasWords).count }
        if total > 0 && failures == total {
            self.session = nil
            return .failure(
                TranslatorFailure(
                    message: "Translation failed for every piece of text in this batch."))
        }
        return .success(out.map { $0 ?? [] })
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
