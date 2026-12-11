//
//  Packer.swift
//  Shared (Extension)/Core
//
//  Packs units into AttributedString requests, tags each run so it can be found in
//  the translation, and maps the translated runs back to their units. Batch.swift
//  runs these steps for one batch. Core/ is Foundation only, so the root
//  Package.swift also compiles it, outside the Xcode project, for the tests in
//  tests/swift and the bench in bench/swift.
//

import Foundation

/// Tags each run of the source with (unit index << 16 | run index).
enum RunKey: AttributedStringKey {
    typealias Value = Int
    static let name = "com.bhendo.oversetter.run"

    static func tag(unit u: Int, run r: Int) -> Int { u << 16 | r }
    static func unit(of tag: Int) -> Int { tag >> 16 }
    static func run(of tag: Int) -> Int { tag & 0xFFFF }
}

enum Packer {
    /// How many units go in one request. The defaults are what the extension ships.
    struct Limits: Codable, Sendable {
        /// Units up to this many characters are packed together. Longer ones are
        /// usually several sentences already and go alone.
        var shortUnit = 80
        /// The most characters one pack holds, counting its units' runs only.
        var packChars = 300
        /// The most units one pack holds.
        var packUnits = 12

        /// Every unit in one request, however long.
        static let none = Limits(shortUnit: .max, packChars: .max, packUnits: .max)
    }

    static let separator = "; "

    /// Groups short units into requests of up to `packUnits` units and `packChars`
    /// characters, in order. A long unit gets a request of its own and does not end
    /// the group being filled, so the short units on either side can share one.
    static func pack(_ units: [[String]], _ limits: Limits = Limits()) -> [[Int]] {
        var packs: [[Int]] = []
        var current: [Int] = []
        var chars = 0
        for (i, unit) in units.enumerated() {
            let n = unit.reduce(0) { $0 + $1.count }
            if n > limits.shortUnit {
                packs.append([i])
                continue
            }
            if !current.isEmpty
                && (chars + n > limits.packChars || current.count >= limits.packUnits)
            {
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
                run[RunKey.self] = RunKey.tag(unit: u, run: r)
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
            let (u, r) = (RunKey.unit(of: key), RunKey.run(of: key))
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
            if let t = got[RunKey.tag(unit: u, run: r)] {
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
