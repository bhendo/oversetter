//
//  Batch.swift
//  Shared (Extension)/Core
//
//  Translates one batch of units: one request per pack (Packer), the translated runs
//  mapped back to their units, and the units that did not map back translated run
//  by run. The model is passed in, so Translator runs this with its session, the
//  bench (bench/swift) with different pack limits, and the tests with a fake.
//

import Foundation

enum Batch {
    struct Outcome: Equatable {
        /// One string per run of each unit, in the order the units came in.
        var translations: [[String]] = []
        /// Requests made for packs.
        var requests = 0
        /// The units translated run by run, because their runs did not map back or
        /// their pack's request failed.
        var fallbacks: [Int] = []
        /// Requests made for single runs by those fallbacks.
        var runRequests = 0
        /// Runs with words left in Norwegian: their own request failed too.
        var untranslated = 0
    }

    /// Translates `units`. `translatePack` translates one pack's source (nil if the
    /// response has no attributed text) and `translateRun` one run. A pack whose
    /// request throws falls back run by run after `failed` sees the error, unless
    /// `failed` throws, which ends the batch with that error: the only error that
    /// leaves the batch.
    static func translate<Failure: Error>(
        _ units: [[String]],
        limits: Packer.Limits = Packer.Limits(),
        pack translatePack: (AttributedString) async throws -> AttributedString?,
        run translateRun: (String) async throws -> String,
        failed: (_ pack: [Int], any Error) async throws(Failure) -> Void
    ) async throws(Failure) -> Outcome {
        var outcome = Outcome()
        var out: [[String]?] = Array(repeating: nil, count: units.count)
        for pack in Packer.pack(units, limits) {
            outcome.requests += 1
            do {
                guard let text = try await translatePack(Packer.source(pack, units)) else {
                    continue
                }
                let runs = Packer.runs(of: text)
                for u in pack { out[u] = Packer.assemble(u, units[u], runs) }
            } catch {
                try await failed(pack, error)
            }
        }

        // A unit that mapped back keeps its pack's translation. One that did not (or
        // whose pack failed) has its runs translated on their own.
        for (u, mapped) in out.enumerated() {
            if let mapped {
                outcome.translations.append(mapped)
                continue
            }
            outcome.fallbacks.append(u)
            var runs: [String] = []
            for src in units[u] {
                guard Packer.hasWords(src) else {
                    runs.append(src)
                    continue
                }
                outcome.runRequests += 1
                if let t = try? await translateRun(src) {
                    runs.append(t)
                } else {
                    outcome.untranslated += 1
                    runs.append(src)
                }
            }
            outcome.translations.append(runs)
        }
        return outcome
    }
}
