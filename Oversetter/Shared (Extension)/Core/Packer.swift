//
//  Packer.swift
//  Shared (Extension)/Core
//
//  The pure half of Translator: packs units into AttributedString requests, tags each
//  run so it can be found in the translation, and maps the translated runs back to
//  their units. Core/ is Foundation only, so the root Package.swift also compiles it,
//  for the tests in tests/swift, without the Translation framework.
//

import Foundation

/// Tags each run of the source with (unit index << 16 | run index).
enum RunKey: AttributedStringKey {
    typealias Value = Int
    static let name = "com.bhendo.oversetter.run"
}

enum Packer {
    /// Units up to this many characters are packed together. Longer ones are
    /// usually several sentences already and go alone.
    static let shortUnit = 80
    static let packChars = 300
    static let packUnits = 12
    static let separator = "; "

    /// Groups short units into requests of up to `packUnits` units and `packChars`
    /// characters, in order. A long unit gets a request of its own and does not end
    /// the group being filled, so the short units on either side can share one.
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
