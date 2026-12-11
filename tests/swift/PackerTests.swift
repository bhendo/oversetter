// Packer: packing units into requests, tagging their runs, and mapping the translated
// runs back. The model is stood in for by AttributedStrings built here, shaped like
// the responses TranslationSession gives (see Translator.swift for what it does).

import Foundation
import Testing

@testable import OversetterCore

/// The RunKey value of run `r` of unit `u`. Also used by BatchTests.
func tag(_ u: Int, _ r: Int) -> Int { RunKey.tag(unit: u, run: r) }

/// A model response: text pieces, each with the run tag it kept, or nil for untagged text.
/// Also used by BatchTests.
func response(_ pieces: [(String, Int?)]) -> AttributedString {
    var s = AttributedString()
    for (text, key) in pieces {
        var piece = AttributedString(text)
        piece[RunKey.self] = key
        s += piece
    }
    return s
}

/// A unit of `n` characters in one run. Also used by BatchTests.
func unit(chars n: Int) -> [String] { [String(repeating: "a", count: n)] }

/// The limits the extension ships with.
private let shipping = Packer.Limits()

@Suite struct Pack {
    @Test func packsShortUnitsIntoOneRequest() {
        #expect(Packer.pack([["Forsiden"], ["Nyheter"], ["Sport"]]) == [[0, 1, 2]])
    }

    @Test func noUnitsNoRequests() {
        #expect(Packer.pack([]).isEmpty)
    }

    @Test func aLongUnitGoesAlone() {
        let units = [unit(chars: shipping.shortUnit), unit(chars: shipping.shortUnit + 1)]
        #expect(Packer.pack(units) == [[1], [0]])
    }

    @Test func countsTheCharactersOfEveryRun() {
        let half = String(repeating: "a", count: shipping.shortUnit / 2)
        let units = [["Les ", half, " om ", half], ["Sport"]]
        #expect(Packer.pack(units) == [[0], [1]])
    }

    /// The short units on either side of a long one still share a request.
    @Test func aLongUnitDoesNotSplitTheShortOnesAroundIt() {
        let units = [["Forsiden"], unit(chars: shipping.shortUnit + 1), ["Sport"]]
        #expect(Packer.pack(units) == [[1], [0, 2]])
    }

    @Test func atMostPackUnitsPerRequest() {
        let units = (0..<(2 * shipping.packUnits + 1)).map { ["Meny \($0)"] }
        let packs = Packer.pack(units)
        #expect(packs.map(\.count) == [shipping.packUnits, shipping.packUnits, 1])
        #expect(packs.flatMap { $0 } == Array(units.indices))
    }

    @Test func atMostPackCharsPerRequest() {
        let n = shipping.packChars / 5
        let units = Array(repeating: unit(chars: n), count: 5) + [["Sport"]]
        #expect(Packer.pack(units) == [[0, 1, 2, 3, 4], [5]])
    }

    @Test func followsTheLimitsItIsGiven() {
        let limits = Packer.Limits(shortUnit: 5, packChars: 8, packUnits: 2)
        let units = [["Nyheter"], ["Sport"], ["Vær"], ["Kultur"], ["Meny"], ["Tv"], ["Ja"]]
        // Over 5 characters, alone: Nyheter, Kultur. Meny would take Sport + Vær past 8
        // characters; Ja would make Meny + Tv 3 units.
        #expect(Packer.pack(units, limits) == [[0], [3], [1, 2], [4, 5], [6]])
    }

    @Test func noLimitsPacksEveryUnitIntoOneRequest() {
        let units = [["Forsiden"], unit(chars: 10 * shipping.packChars), ["Sport"]]
        #expect(Packer.pack(units, .none) == [[0, 1, 2]])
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
        let units = [["Forsiden"], unit(chars: shipping.shortUnit + 1), ["Sport"]]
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
