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

import Foundation
import Translation
import os

private let log = Logger(subsystem: "com.bhendo.Oversetter.Extension", category: "translate")

let norwegian = Locale.Language(identifier: "nb")
let english = Locale.Language(identifier: "en")

/// Tags each run of the source with (unit index << 16 | run index).
enum RunKey: AttributedStringKey {
    typealias Value = Int
    static let name = "com.bhendo.oversetter.run"
}

struct TranslatorFailure: Error {
    let message: String
}

enum Packer {
    /// Units up to this many characters are packed together. Longer ones are
    /// usually several sentences already and go alone.
    static let shortUnit = 80
    static let packChars = 300
    static let packUnits = 12
    static let separator = "; "

    /// Groups consecutive short units into one request each.
    static func pack(_ units: [[String]]) -> [[Int]] {
        var packs: [[Int]] = []
        var current: [Int] = []
        var chars = 0
        for (i, unit) in units.enumerated() {
            let n = unit.reduce(0) { $0 + $1.count }
            if n > shortUnit {
                packs.append([i])
                continue
            }
            if !current.isEmpty && (chars + n > packChars || current.count >= packUnits) {
                packs.append(current)
                current = []
                chars = 0
            }
            current.append(i)
            chars += n
        }
        if !current.isEmpty { packs.append(current) }
        return packs
    }

    static func source(_ pack: [Int], _ units: [[String]]) -> AttributedString {
        var s = AttributedString()
        for (k, u) in pack.enumerated() {
            if k > 0 { s += AttributedString(separator) }
            for (r, text) in units[u].enumerated() {
                var run = AttributedString(text)
                run[RunKey.self] = u << 16 | r
                s += run
            }
        }
        return s
    }

    struct Runs {
        var text: [Int: String] = [:]
        /// Units whose runs came back in a different order than they went in.
        var reordered: Set<Int> = []
    }

    /// The translated text of every tagged run, by tag.
    static func runs(of text: AttributedString) -> Runs {
        var out = Runs()
        var lastRun: [Int: Int] = [:]
        for run in text.runs {
            guard let key = run[RunKey.self] else { continue }
            let (u, r) = (key >> 16, key & 0xFFFF)
            if let prev = lastRun[u], r < prev { out.reordered.insert(u) }
            lastRun[u] = r
            out.text[key, default: ""] += String(text[run.range].characters)
        }
        return out
    }

    /// One string per run of unit `u`, or nil if the runs cannot go back into their
    /// nodes: a run with words did not come back (merged into a neighbour), or the
    /// model moved words across runs ("kan det komme" → "could … fall"), which would
    /// read scrambled when written back in source order.
    static func assemble(_ u: Int, _ unit: [String], _ runs: Runs) -> [String]? {
        if runs.reordered.contains(u) { return nil }
        let got = runs.text
        var out: [String] = []
        for (r, src) in unit.enumerated() {
            if let t = got[u << 16 | r] {
                out.append(t)
            } else if hasWords(src) {
                return nil
            } else {
                out.append("")  // punctuation or space the model moved into another run
            }
        }
        // The pack separator sometimes ends up attached to the unit's last run.
        if let last = out.indices.last, !(unit.last ?? "").hasSuffix(";") {
            var t = out[last]
            while t.last == " " { t.removeLast() }
            if t.last == ";" {
                t.removeLast()
                out[last] = t
            }
        }
        return out
    }

    static func hasWords(_ s: String) -> Bool {
        s.unicodeScalars.contains { CharacterSet.alphanumerics.contains($0) }
    }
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
