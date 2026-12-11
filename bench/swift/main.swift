// The batching bench (#6). Translates the pages bench/capture.spec.js saved with
// each batching strategy, through the extension's own loop (Core/Batch.swift) and
// a real .highFidelity session, and writes what each strategy cost and the English
// it gave. Local only: it needs Apple Intelligence.
//
//   make bench-capture   real pages → bench/corpus/ (Playwright, network)
//   make bench           bench/corpus/ → bench/results/
//
// Options (make bench ARGS="..."):
//   --runs N           time each strategy N times and report the median (default 1)
//   --page NAME        only this page; repeat for more (default: every page)
//   --strategy NAME    only this strategy; repeat for more (default: all)

import Foundation
import Translation

// Core's types are internal to the extension, so the bench imports them as tests do.
// That needs a debug build (-enable-testing), which make bench uses; the model's time
// dwarfs the loop's.
@testable import OversetterCore

struct Strategy: Codable {
    let name: String
    let about: String
    /// The content batching it uses: a capture's name in bench/corpus.
    let batching: String
    let limits: Packer.Limits
}

let strategies = [
    Strategy(
        name: "baseline", about: "content.js and Packer as shipped", batching: "shipped",
        limits: Packer.Limits()),
    Strategy(
        name: "page-packed", about: "the whole page in one batch, packed as shipped",
        batching: "page", limits: Packer.Limits()),
    Strategy(
        name: "page-one-request", about: "the whole page in one request, no pack limits",
        batching: "page", limits: .none),
    Strategy(
        name: "no-packing", about: "one request per unit", batching: "shipped",
        limits: Packer.Limits(packUnits: 1)),
    Strategy(
        name: "packs-600x24", about: "packs of up to 600 characters and 24 units",
        batching: "shipped", limits: Packer.Limits(packChars: 600, packUnits: 24)),
    Strategy(
        name: "packs-1000x50", about: "packs of up to 1,000 characters and 50 units",
        batching: "shipped", limits: Packer.Limits(packChars: 1000, packUnits: 50)),
    Strategy(
        name: "paragraphs-packed",
        about: "units up to 600 characters packed too, in packs of up to 1,000 and 12 units",
        batching: "shipped",
        limits: Packer.Limits(shortUnit: 600, packChars: 1000, packUnits: 12)),
    Strategy(
        name: "batches-300-1600",
        about: "content batches of 300 characters, then 1,600 (and 60 units)",
        batching: "bigger", limits: Packer.Limits()),
]

// MARK: - Corpus and results

/// One page as content.js sent it under one batching (bench/capture.spec.js).
struct Capture: Decodable {
    let page: String
    let url: String
    let batching: String
    let captured: String
    let batches: [[[String]]]
}

struct Request: Codable {
    let units: Int
    let chars: Int
    let seconds: Double
    let failed: Bool
    /// Units with a tagged run in the response, and its length: whether a long request
    /// came back whole.
    let unitsBack: Int
    let charsBack: Int
}

/// One run of one strategy on one page.
struct Run: Codable {
    var firstSeconds = 0.0
    var totalSeconds = 0.0
    var requests = 0
    /// Batch.Outcome's units, by key: fitted to their runs in reading order, retried
    /// alone, and translated run by run.
    var moved: [String] = []
    var retried: [String] = []
    var fallbacks: [String] = []
    var runRequests = 0
    var untranslated = 0
    var errors: [String] = []
    /// Every pack request, in order; run-by-run requests are not timed one by one.
    var packs: [Request] = []
    /// The English for each unit, by unit key (its runs joined by ␞, as content.js keys them).
    var english: [String: [String]] = [:]
}

struct StrategyResult: Codable {
    let strategy: Strategy
    /// How many batches its capture sends.
    let batches: Int
    let runs: [Run]
    /// Units whose English differed between runs: how much the model varies by itself.
    let unstable: Int

    var median: (first: Double, total: Double) {
        func mid(_ xs: [Double]) -> Double { xs.sorted()[xs.count / 2] }
        return (mid(runs.map(\.firstSeconds)), mid(runs.map(\.totalSeconds)))
    }
}

struct PageResult: Codable {
    let page: String
    let url: String
    let captured: String
    /// Every unit, in the order content.js sends the whole page (viewport first).
    let units: [[String]]
    let strategies: [StrategyResult]
}

func key(_ unit: [String]) -> String { unit.joined(separator: "␞") }

/// How many units have a tagged run in `text`.
func unitCount(_ text: AttributedString) -> Int {
    Set(text.runs.compactMap { $0[RunKey.self].map(RunKey.unit(of:)) }).count
}

// MARK: - Running

let norwegian = Locale.Language(identifier: "nb")
let english = Locale.Language(identifier: "en")

@available(macOS 26.4, *)
func run(_ strategy: Strategy, _ batches: [[[String]]]) async throws -> Run {
    let session = TranslationSession(
        installedSource: norwegian, target: english, preferredStrategy: .highFidelity)
    // Load the model before the clock starts, as it is once the extension has run.
    _ = try await session.translate("Hei, verden.")

    let clock = ContinuousClock()
    let start = clock.now
    var out = Run()
    for (n, batch) in batches.enumerated() {
        let outcome = await Batch.translate(
            batch, limits: strategy.limits,
            pack: { source in
                let t0 = clock.now
                var text: AttributedString?
                defer {
                    let seconds = (clock.now - t0) / .seconds(1)
                    out.packs.append(
                        Request(
                            units: unitCount(source), chars: source.characters.count,
                            seconds: seconds, failed: text == nil,
                            unitsBack: text.map(unitCount) ?? 0,
                            charsBack: text?.characters.count ?? 0))
                }
                text = try await session.translate(source).attributedTargetText
                return text
            },
            run: { try await session.translate($0).targetText },
            failed: { pack, error in
                out.errors.append("pack of \(pack.count) units: \(error)")
            })
        if n == 0 { out.firstSeconds = (clock.now - start) / .seconds(1) }
        out.requests += outcome.requests
        out.moved += outcome.moved.map { key(batch[$0]) }
        out.retried += outcome.retried.map { key(batch[$0]) }
        out.fallbacks += outcome.fallbacks.map { key(batch[$0]) }
        out.runRequests += outcome.runRequests
        out.untranslated += outcome.untranslated
        for (unit, english) in zip(batch, outcome.translations) { out.english[key(unit)] = english }
    }
    out.totalSeconds = (clock.now - start) / .seconds(1)
    return out
}

// MARK: - Reports

func format(_ s: Double) -> String { String(format: "%.1f s", s) }

/// One table row per strategy: what it cost on `page`.
func table(_ page: PageResult) -> String {
    let chars = page.units.reduce(0) { $0 + $1.reduce(0) { $0 + $1.count } }
    var md = "## \(page.page)\n\n\(page.url), \(page.units.count) units, \(chars) characters\n\n"
    md += "| Strategy | Batches | Requests | Moved | Retried | Fallbacks | Run requests | "
    md += "Untranslated | First English | Total | Unstable | Errors |\n"
    md += "|---|--:|--:|--:|--:|--:|--:|--:|--:|--:|--:|--:|\n"
    for s in page.strategies {
        let r = s.runs[0]
        let (first, total) = s.median
        md += "| \(s.strategy.name) | \(s.batches) | \(r.requests) | \(r.moved.count) | "
        md += "\(r.retried.count) | \(r.fallbacks.count) | \(r.runRequests) | "
        md += "\(r.untranslated) | \(format(first)) | \(format(total)) | \(s.unstable) | "
        md += "\(r.errors.count) |\n"
    }
    return md + "\n"
}

/// A unit's English with each run keeping its source's leading and trailing space,
/// which the model may have dropped, as content.js keeps them when it writes the
/// runs into their nodes. Without it, runs that are separate words read glued.
func shown(_ unit: [String], _ english: [String]) -> String {
    zip(unit, english).map { src, value in
        var value = value
        if src.first?.isWhitespace == true && value.first?.isWhitespace != true {
            value = " " + value
        }
        if src.last?.isWhitespace == true && value.last?.isWhitespace != true { value += " " }
        return value
    }.joined()
}

/// The units the strategies translated differently, each with every distinct
/// English and the strategies that gave it.
func sideBySide(_ page: PageResult) -> String {
    var md = "# \(page.page): units the strategies translated differently\n\n"
    md += "\(page.url), captured \(page.captured). Each run keeps its Norwegian's edge "
    md += "spaces, as on the page; ⇄ marks a unit whose words moved across its runs, and "
    md += "⟲ one translated run by run.\n\n"
    var differing = 0
    for (i, unit) in page.units.enumerated() {
        let k = key(unit)
        var byEnglish: [(String, [String])] = []
        for s in page.strategies {
            let r = s.runs[0]
            var text = r.english[k].map { shown(unit, $0) } ?? "(not in this capture)"
            if r.moved.contains(k) { text += " ⇄" }
            if r.fallbacks.contains(k) { text += " ⟲" }
            if let same = byEnglish.firstIndex(where: { $0.0 == text }) {
                byEnglish[same].1.append(s.strategy.name)
            } else {
                byEnglish.append((text, [s.strategy.name]))
            }
        }
        guard byEnglish.count > 1 else { continue }
        differing += 1
        md += "### \(i + 1). \(unit.joined())\n\n"
        for (text, names) in byEnglish { md += "- **\(names.joined(separator: ", "))**: \(text)\n" }
        md += "\n"
    }
    return md + "\(differing) of \(page.units.count) units differ.\n"
}

// MARK: - Main

struct Options {
    var runs = 1
    var pages: Set<String> = []
    var strategies: Set<String> = []
}

func stderr(_ line: String) { FileHandle.standardError.write(Data((line + "\n").utf8)) }

func parse(_ args: [String]) -> Options {
    var options = Options()
    var it = args.makeIterator()
    while let arg = it.next() {
        switch arg {
        case "--runs": options.runs = max(1, Int(it.next() ?? "") ?? 1)
        case "--page": if let page = it.next() { options.pages.insert(page) }
        case "--strategy": if let name = it.next() { options.strategies.insert(name) }
        default:
            stderr("unknown option \(arg)")
            exit(2)
        }
    }
    return options
}

@available(macOS 26.4, *)
func bench(_ options: Options) async throws {
    let corpus = URL(filePath: "bench/corpus")
    let results = URL(filePath: "bench/results")

    // Captures by page, then by batching.
    var captures: [String: [String: Capture]] = [:]
    let files =
        (try? FileManager.default.contentsOfDirectory(at: corpus, includingPropertiesForKeys: nil))
        ?? []
    for file in files where file.pathExtension == "json" {
        let capture = try JSONDecoder().decode(Capture.self, from: Data(contentsOf: file))
        captures[capture.page, default: [:]][capture.batching] = capture
    }
    if captures.isEmpty {
        stderr("No pages in bench/corpus. Run make bench-capture first.")
        exit(1)
    }

    let chosen = strategies.filter {
        options.strategies.isEmpty || options.strategies.contains($0.name)
    }
    try FileManager.default.createDirectory(at: results, withIntermediateDirectories: true)
    var summary = "# Batching bench\n\n"
    summary += "Median of \(options.runs) run(s). Strategies:\n\n"
    for s in chosen { summary += "- **\(s.name)**: \(s.about)\n" }
    summary += "\n"

    for page in captures.keys.sorted() where options.pages.isEmpty || options.pages.contains(page) {
        guard let whole = captures[page]?["page"] else {
            stderr("\(page): no whole-page capture; skipped")
            continue
        }
        var done: [StrategyResult] = []
        for strategy in chosen {
            guard let capture = captures[page]?[strategy.batching] else {
                stderr("\(page) \(strategy.name): no \(strategy.batching) capture; skipped")
                continue
            }
            var runs: [Run] = []
            for n in 1...options.runs {
                let r = try await run(strategy, capture.batches)
                stderr(
                    "\(page) \(strategy.name) run \(n): first \(format(r.firstSeconds)), "
                        + "total \(format(r.totalSeconds)), \(r.requests) requests, "
                        + "\(r.moved.count) moved, \(r.retried.count) retried, "
                        + "\(r.fallbacks.count) fallbacks, \(r.errors.count) errors")
                runs.append(r)
            }
            let unstable = Set(runs.flatMap { $0.english.keys }).filter { k in
                Set(runs.map { $0.english[k] ?? [] }).count > 1
            }.count
            done.append(
                StrategyResult(
                    strategy: strategy, batches: capture.batches.count, runs: runs,
                    unstable: unstable))
        }
        let result = PageResult(
            page: page, url: whole.url, captured: whole.captured,
            units: whole.batches.flatMap { $0 },
            strategies: done)

        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        try encoder.encode(result).write(to: results.appending(path: "\(page).json"))
        try sideBySide(result).write(
            to: results.appending(path: "\(page).md"), atomically: true, encoding: .utf8)
        summary += table(result)
    }

    try summary.write(to: results.appending(path: "summary.md"), atomically: true, encoding: .utf8)
    print(summary)
}

if #available(macOS 26.4, *) {
    try await bench(parse(Array(CommandLine.arguments.dropFirst())))
} else {
    stderr("The bench needs macOS 26.4 or later.")
    exit(1)
}
