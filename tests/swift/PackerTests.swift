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

@Suite struct Pieces {
    @Test func eachUnitsEnglishInTheOrderItReads() {
        let text = response([
            ("Snow ", tag(0, 2)), ("could fall", tag(0, 1)), (" now", tag(0, 0)), ("; ", nil),
            ("Sports", tag(1, 0)),
        ])
        #expect(
            Packer.pieces(of: text, [0, 1]) == [
                0: pieces([("Snow ", 2), ("could fall", 1), (" now", 0)]),
                1: pieces([("Sports", 0)]),
            ])
    }

    @Test func untaggedTextIsTheUnitsOwnWhenItIsAlone() {
        let text = response([("Read", tag(3, 0)), (" the", nil), (" case", tag(3, 1))])
        #expect(
            Packer.pieces(of: text, [3]) == [3: pieces([("Read", 0), (" the", nil), (" case", 1)])])
    }
}

/// A unit's English: text pieces, each with the run it was tagged with, or nil.
private func pieces(_ pieces: [(String, Int?)]) -> [Packer.Piece] {
    pieces.map { Packer.Piece(run: $0.1, text: $0.0) }
}

@Suite struct Assemble {
    private func assemble(
        _ unit: [String], _ english: [(String, Int?)], alone: Bool = true
    ) -> Packer.Assembled? {
        Packer.assemble(unit, pieces(english), alone: alone)
    }

    @Test(arguments: [true, false])
    func oneStringPerRun(alone: Bool) {
        let out = assemble(
            ["Les ", "mer", "."], [("Read ", 0), ("more", 1), (".", 2)], alone: alone)
        #expect(out == Packer.Assembled(runs: ["Read ", "more", "."]))
    }

    /// From Wikipedia's Brunost: the verb comes back after the link it stood before. It
    /// joins the text after the link, not the link.
    @Test(arguments: [true, false])
    func movedWordsGoWhereTheEnglishReadsRight(alone: Bool) {
        let out = assemble(
            ["I ", "1805", " skrev ", "Ole Olsen Evenstad", " sitt ostemanuskript"],
            [
                ("In ", 0), ("1805, ", 1), ("Ole Olsen Evenstad ", 3), ("wrote ", 2),
                ("his cheese manuscript", 4),
            ], alone: alone)
        #expect(
            out
                == Packer.Assembled(
                    runs: [
                        "In ", "1805, ", "", "Ole Olsen Evenstad ", "wrote his cheese manuscript",
                    ],
                    moved: true))
    }

    /// The model put the hyphen, which belongs to the text after the link, inside it.
    @Test func wordsInsideALinkJoinIt() {
        let out = assemble(
            ["store ", "millionbøter", " for rederiet"],
            [("major ", 0), ("million", 1), ("-", 2), ("dollar fines ", 1), ("for the line", 2)])
        #expect(out?.runs == ["major ", "million-dollar fines ", "for the line"])
        #expect(out?.moved == true)
    }

    /// Keeping the opening in place would keep more characters, and empty both links.
    @Test func linksKeepTheirWordsBeforeLongerTextKeepsItsPlace() {
        let out = assemble(
            ["Med på denne ekspedisjonen var ", "Wisting", " og ", "Hanssen"],
            [
                ("Wisting ", 1), ("and ", 2), ("Hanssen ", 3),
                ("were on this expedition with him", 0),
            ])
        #expect(
            out?.runs == ["", "Wisting ", "and ", "Hanssen were on this expedition with him"])
    }

    /// Either piece of run 0 could stay. The long one does, and the link keeps its place.
    @Test func mostOfARunStaysWhenTheModelSplitsIt() {
        let out = assemble(
            ["Det skal legges ut et referat i systemet «", "eInnsyn", "»."],
            [
                ("A report will be published in the “", 0), ("eInnsyn", 1), ("” ", 2),
                ("system", 0), (".", 2),
            ])
        #expect(out?.runs == ["A report will be published in the “", "eInnsyn", "” system."])
    }

    /// Whatever order the runs come back in, some split and others missing, the page
    /// reads what the model wrote.
    @Test func readsAsTheModelWroteItInAnyOrder() {
        let unit = ["Nå ", "kan", " det komme ", "snø"]
        let english = ["now ", "could ", "there be ", "snow "]
        var orders: [[Int]] = [[]]
        for _ in unit { orders = orders.flatMap { o in unit.indices.map { o + [$0] } } }
        for order in orders {
            let out = assemble(unit, order.map { (english[$0], $0) })
            #expect(out?.runs.joined() == order.map { english[$0] }.joined())
            #expect(out?.moved == (order != [0, 1, 2, 3]))
        }
    }

    /// The model merged a worded run into its neighbour. In a request of its own, the
    /// unit's English is all there.
    @Test func aMissingRunIsEmptyWhenTheUnitWasAlone() {
        let out = assemble(["Les ", "mer"], [("Read more", 0)])
        #expect(out == Packer.Assembled(runs: ["Read more", ""], moved: true))
    }

    /// In a shared one, the words may have gone to another unit.
    @Test func nilWhenARunWithWordsIsMissingFromASharedRequest() {
        #expect(assemble(["Les ", "mer"], [("Read more", 0)], alone: false) == nil)
    }

    @Test(arguments: [true, false])
    func emptyStringForAMissingRunWithoutWords(alone: Bool) {
        let out = assemble(["Les mer", "."], [("Read more.", 0)], alone: alone)
        #expect(out == Packer.Assembled(runs: ["Read more.", ""]))
    }

    @Test(arguments: [true, false])
    func nilWhenNothingCameBack(alone: Bool) {
        #expect(assemble(["Sport"], [], alone: alone) == nil)
    }

    @Test func textWithoutATagJoinsTheLongerRunBesideIt() {
        let out = assemble(
            ["Les hele saken i ", "Nordlys", " i dag"],
            [("Read the whole story ", 0), ("in ", nil), ("Nordlys", 1), (" today", 2)])
        #expect(out?.runs == ["Read the whole story in ", "Nordlys", " today"])
        #expect(out?.moved == true)
    }

    @Test func textGoesInTheLongestRunWhenEveryTagIsLost() {
        let out = assemble(["Les ", "hele saken", " nå"], [("Read the whole story now", nil)])
        #expect(out?.runs == ["", "Read the whole story now", ""])
    }

    @Test(arguments: ["Privacy;", "Privacy; ", "Privacy;  "])
    func stripsASeparatorTheModelLeftOnTheLastRun(translated: String) {
        #expect(assemble(["Personvern"], [(translated, 0)], alone: false)?.runs == ["Privacy"])
    }

    /// #14: the model folded the final period into the link, and the separator with it.
    @Test func stripsASeparatorLeftBeforeAnEmptyLastRun() {
        let out = assemble(
            ["Siden ble gjengitt med ", "Parsoid", "."],
            [("The page was reproduced with ", 0), ("Parsoid.; ", 1)], alone: false)
        #expect(out?.runs == ["The page was reproduced with ", "Parsoid.", ""])
    }

    @Test func stripsASeparatorLeftOnMovedWords() {
        let out = assemble(
            ["Nå ", "kan det komme snø"], [("Snow could fall ", 1), ("now; ", 0)], alone: false)
        #expect(out?.runs == ["", "Snow could fall now"])
    }

    @Test func keepsASemicolonTheSourceEndsWith() {
        #expect(assemble(["Merk;"], [("Note;", 0)])?.runs == ["Note;"])
    }

    @Test func leavesSemicolonsOnEarlierRuns() {
        let out = assemble(["Først; ", "så"], [("First; ", 0), ("then", 1)])
        #expect(out?.runs == ["First; ", "then"])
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
