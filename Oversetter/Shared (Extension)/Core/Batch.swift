//
//  Batch.swift
//  Shared (Extension)/Core
//
//  Translates one batch of units: one request per pack (Packer), the translated runs
//  mapped back to their units, a request of its own for a unit that lost words in a
//  shared pack, and run by run for what is still missing. The model is passed in, so
//  Translator runs this with its session, the bench (bench/swift) with different pack
//  limits, and the tests with a fake.
//

import Foundation

enum Batch {
    struct Outcome: Equatable {
        /// One string per run of each unit, in the order the units came in. A unit's
        /// strings join into its English, spaces included.
        var translations: [[String]] = []
        /// Requests made for packs, and for units retried alone.
        var requests = 0
        /// The units whose English was fitted to their runs in reading order, because
        /// the model moved words across runs or merged runs (Packer.Assembled.moved).
        var moved: [Int] = []
        /// The units that did not come back whole from a shared pack, or whose shared
        /// pack failed, and got a request of their own.
        var retried: [Int] = []
        /// The units translated run by run, because their own request gave no English.
        var fallbacks: [Int] = []
        /// Requests made for single runs by those fallbacks.
        var runRequests = 0
        /// Runs with words left in Norwegian: their own request failed too.
        var untranslated = 0
    }

    /// Translates `units`. `translatePack` translates one pack's source (nil if the
    /// response has no attributed text) and `translateRun` one run. `failed` sees the
    /// error of every pack request that throws, retries included, and its units are
    /// then translated the next way down, unless `failed` throws, which ends the batch
    /// with that error: the only error that leaves the batch.
    static func translate<Failure: Error>(
        _ units: [[String]],
        limits: Packer.Limits = Packer.Limits(),
        pack translatePack: (AttributedString) async throws -> AttributedString?,
        run translateRun: (String) async throws -> String,
        failed: (_ pack: [Int], any Error) async throws(Failure) -> Void
    ) async throws(Failure) -> Outcome {
        var outcome = Outcome()
        var out: [Packer.Assembled?] = Array(repeating: nil, count: units.count)
        var packs = Packer.pack(units, limits)[...]
        while let pack = packs.popFirst() {
            let alone = pack.count == 1
            outcome.requests += 1
            do {
                if let text = try await translatePack(Packer.source(pack, units)) {
                    let pieces = Packer.pieces(of: text, pack)
                    for u in pack {
                        out[u] = Packer.assemble(units[u], pieces[u] ?? [], alone: alone)
                    }
                }
            } catch {
                try await failed(pack, error)
            }
            // The model gives the same answer to the same request, so only a unit that
            // shared one can do better alone.
            if !alone {
                let missing = pack.filter { out[$0] == nil }
                outcome.retried += missing
                packs += missing.map { [$0] }
            }
        }

        // What is still missing has its runs translated on their own, each without its
        // sentence. The model then drops the space at a run's edges, so it is put back.
        for (u, assembled) in out.enumerated() {
            if let assembled {
                if assembled.moved { outcome.moved.append(u) }
                outcome.translations.append(assembled.runs)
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
                    runs.append(withEdgeSpace(of: src, t))
                } else {
                    outcome.untranslated += 1
                    runs.append(src)
                }
            }
            outcome.translations.append(runs)
        }
        return outcome
    }

    /// `english` with its edge space replaced by `run`'s.
    private static func withEdgeSpace(of run: String, _ english: String) -> String {
        let lead = run.prefix(while: \.isWhitespace)
        let trail = run.reversed().prefix(while: \.isWhitespace).reversed()
        return lead + english.trimmingCharacters(in: .whitespacesAndNewlines) + String(trail)
    }
}
