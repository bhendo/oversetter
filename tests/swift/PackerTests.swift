// Packer: packing units into requests, tagging their runs, and mapping the translated
// runs back. The model is stood in for by AttributedStrings built here, shaped like
// the responses TranslationSession gives (see Translator.swift for what it does).

import Foundation
import Testing

@testable import OversetterCore

/// The RunKey value of run `r` of unit `u`.
private func tag(_ u: Int, _ r: Int) -> Int { u << 16 | r }

/// A model response: text pieces, each with the run tag it kept, or nil for untagged text.
private func response(_ pieces: [(String, Int?)]) -> AttributedString {
    var s = AttributedString()
    for (text, key) in pieces {
        var piece = AttributedString(text)
        piece[RunKey.self] = key
        s += piece
    }
    return s
}

/// A unit of `n` characters in one run.
private func unit(chars n: Int) -> [String] { [String(repeating: "a", count: n)] }

@Suite struct Pack {
    @Test func packsShortUnitsIntoOneRequest() {
        #expect(Packer.pack([["Forsiden"], ["Nyheter"], ["Sport"]]) == [[0, 1, 2]])
    }

    @Test func noUnitsNoRequests() {
        #expect(Packer.pack([]).isEmpty)
    }

    @Test func aLongUnitGoesAlone() {
        let units = [unit(chars: Packer.shortUnit), unit(chars: Packer.shortUnit + 1)]
        #expect(Packer.pack(units) == [[1], [0]])
    }

    @Test func countsTheCharactersOfEveryRun() {
        let half = String(repeating: "a", count: Packer.shortUnit / 2)
        let units = [["Les ", half, " om ", half], ["Sport"]]
        #expect(Packer.pack(units) == [[0], [1]])
    }

    /// The short units on either side of a long one still share a request.
    @Test func aLongUnitDoesNotSplitTheShortOnesAroundIt() {
        let units = [["Forsiden"], unit(chars: Packer.shortUnit + 1), ["Sport"]]
        #expect(Packer.pack(units) == [[1], [0, 2]])
    }

    @Test func atMostPackUnitsPerRequest() {
        let units = (0..<(2 * Packer.packUnits + 1)).map { ["Meny \($0)"] }
        let packs = Packer.pack(units)
        #expect(packs.map(\.count) == [Packer.packUnits, Packer.packUnits, 1])
        #expect(packs.flatMap { $0 } == Array(units.indices))
    }

    @Test func atMostPackCharsPerRequest() {
        let n = Packer.packChars / 5
        let units = Array(repeating: unit(chars: n), count: 5) + [["Sport"]]
        #expect(Packer.pack(units) == [[0, 1, 2, 3, 4], [5]])
    }
}

@Suite struct Source {
    @Test func tagsEveryRunAndSeparatesUnits() {
        let units = [["Les ", "mer"], ["Sport"]]
        let s = Packer.source([0, 1], units)
        #expect(String(s.characters) == "Les mer; Sport")
        #expect(s.runs.map { String(s[$0.range].characters) } == ["Les ", "mer", "; ", "Sport"])
        #expect(s.runs.map { $0[RunKey.self] } == [tag(0, 0), tag(0, 1), nil, tag(1, 0)])
    }

    @Test func tagsWithTheUnitsIndexInTheBatchNotInThePack() {
        let units = [["Forsiden"], unit(chars: Packer.shortUnit + 1), ["Sport"]]
        let s = Packer.source([0, 2], units)
        #expect(s.runs.map { $0[RunKey.self] } == [tag(0, 0), nil, tag(2, 0)])
    }
}

@Suite struct Runs {
    @Test func collectsTheTextOfEachTaggedRun() {
        let runs = Packer.runs(
            of: response([
                ("Read ", tag(0, 0)), ("more", tag(0, 1)), ("; ", nil), ("Sports", tag(1, 0)),
            ]))
        #expect(runs.text == [tag(0, 0): "Read ", tag(0, 1): "more", tag(1, 0): "Sports"])
        #expect(runs.reordered.isEmpty)
    }

    @Test func joinsTheTextOfARunTheModelSplit() {
        let runs = Packer.runs(of: response([("Read", tag(0, 0)), (" ", nil), ("on", tag(0, 0))]))
        #expect(runs.text == [tag(0, 0): "Readon"])
    }

    /// "Nå kan det komme snø" with "kan det komme" as a link: English word order puts
    /// the link's words after the subject, so run 1 comes back before run 0.
    @Test func flagsAUnitWhoseRunsComeBackOutOfOrder() {
        let runs = Packer.runs(
            of: response([
                ("Snow ", tag(0, 2)), ("could fall", tag(0, 1)), (" now", tag(0, 0)),
                ("; ", nil), ("Sports", tag(1, 0)),
            ]))
        #expect(runs.reordered == [0])
    }

    @Test func unitsMayComeBackInAnyOrder() {
        let runs = Packer.runs(
            of: response([("Sports", tag(1, 0)), ("; ", nil), ("News", tag(0, 0))]))
        #expect(runs.reordered.isEmpty)
    }
}

@Suite struct Assemble {
    @Test func oneStringPerRunInSourceOrder() {
        let runs = Packer.runs(
            of: response([("Read ", tag(3, 0)), ("more", tag(3, 1)), (".", tag(3, 2))]))
        #expect(Packer.assemble(3, ["Les ", "mer", "."], runs) == ["Read ", "more", "."])
    }

    @Test func nilWhenTheRunsWereReordered() {
        let runs = Packer.runs(of: response([("could fall", tag(0, 1)), (" now", tag(0, 0))]))
        #expect(Packer.assemble(0, ["Nå ", "kan det komme"], runs) == nil)
    }

    /// The model merged a worded run into its neighbour: no node to put it in.
    @Test func nilWhenARunWithWordsIsMissing() {
        let runs = Packer.runs(of: response([("Read more", tag(0, 0))]))
        #expect(Packer.assemble(0, ["Les ", "mer"], runs) == nil)
    }

    @Test func emptyStringForAMissingRunWithoutWords() {
        let runs = Packer.runs(of: response([("Read more.", tag(0, 0))]))
        #expect(Packer.assemble(0, ["Les mer", "."], runs) == ["Read more.", ""])
    }

    @Test(arguments: ["Privacy;", "Privacy; ", "Privacy;  "])
    func stripsASeparatorTheModelLeftOnTheLastRun(translated: String) {
        let runs = Packer.runs(of: response([(translated, tag(0, 0))]))
        #expect(Packer.assemble(0, ["Personvern"], runs) == ["Privacy"])
    }

    @Test func keepsASemicolonTheSourceEndsWith() {
        let runs = Packer.runs(of: response([("Note;", tag(0, 0))]))
        #expect(Packer.assemble(0, ["Merk;"], runs) == ["Note;"])
    }

    @Test func leavesSemicolonsOnEarlierRuns() {
        let runs = Packer.runs(of: response([("First; ", tag(0, 0)), ("then", tag(0, 1))]))
        #expect(Packer.assemble(0, ["Først; ", "så"], runs) == ["First; ", "then"])
    }
}

@Suite struct HasWords {
    @Test(arguments: ["Hei", "blåbær", "Ø", "2026", "«Ja»"])
    func lettersOrDigits(text: String) {
        #expect(Packer.hasWords(text))
    }

    @Test(arguments: ["", " ", ";", " – ", "…", "«»"])
    func onlyPunctuationOrSpace(text: String) {
        #expect(!Packer.hasWords(text))
    }
}

/// pack → source → model → runs → assemble, as Translator.run uses them, with a model
/// that translates each run in place and keeps its tag.
@Test func roundTrip() {
    let english = ["Les ": "Read ", "mer": "more", " om ": " about ", "saken": "the case"]
    let units = [["Les ", "mer", " om ", "saken", "."], ["Personvern"], unit(chars: 100)]
    var out: [[String]?] = Array(repeating: nil, count: units.count)
    for pack in Packer.pack(units) {
        let source = Packer.source(pack, units)
        var translated = AttributedString()
        for run in source.runs {
            let text = String(source[run.range].characters)
            let words = run[RunKey.self] == nil ? text : english[text] ?? text.uppercased()
            translated += AttributedString(words, attributes: run.attributes)
        }
        let runs = Packer.runs(of: translated)
        for u in pack { out[u] = Packer.assemble(u, units[u], runs) }
    }
    #expect(
        out == [
            ["Read ", "more", " about ", "the case", "."], ["PERSONVERN"],
            [String(repeating: "A", count: 100)],
        ])
}
