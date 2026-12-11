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

    /// A stretch of a unit's English, and the run the model tagged it with: nil if the
    /// tag was lost.
    struct Piece: Equatable {
        var run: Int?
        var text: String
    }

    /// The English of each unit in `pack`, by unit, in the order it reads. Untagged
    /// text is the separators between units and is dropped, unless the pack is one
    /// unit: then it is that unit's own, and only its tag was lost.
    static func pieces(of text: AttributedString, _ pack: [Int]) -> [Int: [Piece]] {
        var out: [Int: [Piece]] = [:]
        for (key, range) in text.runs[RunKey.self] {
            let english = String(text[range].characters)
            if let key {
                out[RunKey.unit(of: key), default: []].append(
                    Piece(run: RunKey.run(of: key), text: english))
            } else if pack.count == 1 {
                out[pack[0], default: []].append(Piece(run: nil, text: english))
            }
        }
        return out
    }

    struct Assembled: Equatable {
        /// One string per run of the unit. Joined, they read as the model wrote them.
        var runs: [String]
        /// Some English is not in the run it translates, or a run with words got none.
        /// On the page, a link may hold a neighbour's words or be empty.
        var moved = false
    }

    /// The English for each run of `unit`, or nil if `pieces` may not be all of it:
    /// nothing came back, or a run with words is missing from a request the unit
    /// shared, so those words may be in a neighbour. `alone` says the unit had the
    /// request to itself; a missing run's words were then merged into another run.
    static func assemble(_ unit: [String], _ pieces: [Piece], alone: Bool) -> Assembled? {
        if pieces.isEmpty { return nil }
        let tags = pieces.map(\.run)
        if !alone, unit.indices.contains(where: { hasWords(unit[$0]) && !tags.contains($0) }) {
            return nil
        }
        let runs = places(for: pieces, in: unit)
        var out = Assembled(runs: Array(repeating: "", count: unit.count))
        for (piece, r) in zip(withoutSeparator(pieces, unit), runs) { out.runs[r] += piece.text }
        out.moved = runs != tags || zip(unit, out.runs).contains { hasWords($0) && $1.isEmpty }
        return out
    }

    /// `pieces` without the pack separator, which the model sometimes attaches to a
    /// unit's last words. A semicolon the Norwegian ends with stays.
    private static func withoutSeparator(_ pieces: [Piece], _ unit: [String]) -> [Piece] {
        guard var last = pieces.last, unit.last?.hasSuffix(";") != true else { return pieces }
        while last.text.last == " " { last.text.removeLast() }
        guard last.text.popLast() == ";" else { return pieces }
        return pieces.dropLast() + [last]
    }

    /// The run to write each piece into. The runs' nodes have a fixed order on the
    /// page, and English word order can differ from it ("I 1805 skrev Evenstad" → "In
    /// 1805, Evenstad wrote"), so for the English to read right, the runs it is written
    /// into must never go back.
    ///
    /// The pieces that can stay in their own run do. Of the ways to choose them, the
    /// best leaves English in the most runs with words, so that links keep theirs, and
    /// then keeps the most characters in place. Every other piece, and one without a
    /// tag, joins the run before or after it, whichever is longer in Norwegian: that is
    /// likelier the sentence than a link in it.
    private static func places(for pieces: [Piece], in unit: [String]) -> [Int] {
        // For each tagged piece, the best choice that ends with it staying: how many runs
        // with words and characters that keeps, and where in `choices` the piece that
        // stays before it is.
        typealias Choice = (piece: Int, run: Int, kept: (runs: Int, chars: Int), before: Int?)
        var choices: [Choice] = []
        for (i, piece) in pieces.enumerated() {
            guard let r = piece.run else { continue }
            let (words, chars) = (hasWords(unit[r]) ? 1 : 0, piece.text.count)
            var best: Choice = (i, r, (words, chars), nil)
            for (j, earlier) in choices.enumerated() where earlier.run <= r {
                let runs = earlier.kept.runs + (earlier.run < r ? words : 0)
                let kept = (runs, earlier.kept.chars + chars)
                if best.kept < kept { best = (i, r, kept, j) }
            }
            choices.append(best)
        }
        var stays: [Choice] = []
        var next = choices.max { $0.kept < $1.kept }
        while let choice = next {
            stays.insert(choice, at: 0)
            next = choice.before.map { choices[$0] }
        }

        return pieces.indices.map { i in
            // The staying pieces on either side. For a piece that stays, both are itself.
            let near = [stays.last { $0.piece <= i }, stays.first { $0.piece >= i }]
            let runs = stays.isEmpty ? Array(unit.indices) : near.compactMap { $0?.run }
            return runs.max { unit[$0].count < unit[$1].count } ?? 0
        }
    }

    static func hasWords(_ s: String) -> Bool {
        s.unicodeScalars.contains { CharacterSet.alphanumerics.contains($0) }
    }
}
