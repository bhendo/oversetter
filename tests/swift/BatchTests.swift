// Batch: the loop Translator runs for each batch, with a fake model in place of the
// TranslationSession. One request per pack, the runs mapped back, a request of its own
// for a unit that lost words in a shared pack, and run by run when that gives nothing.

import Foundation
import Testing

@testable import OversetterCore

private enum Failure: Error {
    case pack, run, setup
}

/// Stands in for the model and records every request. By default it upper-cases each
/// run in place and keeps its tag, as the model keeps custom attributes.
private final class Model {
    var packs: [String] = []
    var runs: [String] = []
    var answerPack: (AttributedString) throws -> AttributedString? = Model.upperCased
    var answerRun: (String) throws -> String = { $0.uppercased() }

    static func upperCased(_ source: AttributedString) -> AttributedString {
        var out = AttributedString()
        for run in source.runs {
            out += AttributedString(
                String(source[run.range].characters).uppercased(), attributes: run.attributes)
        }
        return out
    }

    func translate(
        _ units: [[String]],
        limits: Packer.Limits = Packer.Limits(),
        failed: (_ pack: [Int], any Error) async throws(Failure) -> Void = { _, _ in }
    ) async throws(Failure) -> Batch.Outcome {
        try await Batch.translate(units, limits: limits, pack: pack, run: run, failed: failed)
    }

    private func pack(_ source: AttributedString) async throws -> AttributedString? {
        packs.append(String(source.characters))
        return try answerPack(source)
    }

    private func run(_ source: String) async throws -> String {
        runs.append(source)
        return try answerRun(source)
    }
}

/// A unit too long to be packed: it gets a request of its own.
private let long = unit(chars: Packer.Limits().shortUnit + 1)[0]

@Suite struct BatchTranslate {
    @Test func oneRequestPerPackAndOneStringPerRun() async throws {
        let model = Model()
        let outcome = try await model.translate([["Les ", "mer"], ["Sport"], [long]])
        #expect(model.packs == [long, "Les mer; Sport"])
        #expect(model.runs.isEmpty)
        #expect(
            outcome
                == Batch.Outcome(
                    translations: [["LES ", "MER"], ["SPORT"], [long.uppercased()]], requests: 2))
    }

    @Test func noUnitsNoRequests() async throws {
        let model = Model()
        #expect(try await model.translate([]) == Batch.Outcome())
        #expect(model.packs.isEmpty)
    }

    @Test func packsWithTheLimitsItIsGiven() async throws {
        let model = Model()
        let outcome = try await model.translate(
            [["Nyheter"], ["Sport"], ["Kultur"]], limits: Packer.Limits(packUnits: 1))
        #expect(model.packs == ["Nyheter", "Sport", "Kultur"])
        #expect(outcome.requests == 3)
    }

    /// V2 word order moved words across the link. The English is all there, so it costs
    /// no more requests.
    @Test func aUnitWhoseRunsComeBackReorderedKeepsItsEnglish() async throws {
        let model = Model()
        model.answerPack = { _ in
            response([
                ("Snow could fall", tag(0, 1)), (" now", tag(0, 0)), ("; ", nil),
                ("Sports", tag(1, 0)),
            ])
        }
        let outcome = try await model.translate([["Nå ", "kan det komme snø"], ["Sport"]])
        #expect(model.runs.isEmpty)
        #expect(
            outcome
                == Batch.Outcome(
                    translations: [["", "Snow could fall now"], ["Sports"]], requests: 1,
                    moved: [0]))
    }

    /// Unit 0 lost a run in the pack. It gets a request of its own, and unit 1 keeps the
    /// pack's translation.
    @Test func aUnitThatLostWordsInASharedPackIsRetriedAlone() async throws {
        let model = Model()
        model.answerPack = { source in
            guard String(source.characters).contains(Packer.separator) else {
                return Model.upperCased(source)
            }
            return response([("Read", tag(0, 0)), ("; ", nil), ("more Sports", tag(1, 0))])
        }
        let outcome = try await model.translate([["Les ", "mer"], ["Sport"]])
        #expect(model.packs == ["Les mer; Sport", "Les mer"])
        #expect(model.runs.isEmpty)
        #expect(
            outcome
                == Batch.Outcome(
                    translations: [["LES ", "MER"], ["more Sports"]], requests: 2, retried: [0]))
    }

    /// The same request would get the same answer: a unit that was alone isn't retried.
    @Test func aLoneUnitWithoutAttributedTextGoesRunByRun() async throws {
        let model = Model()
        model.answerPack = { _ in nil }
        let outcome = try await model.translate([["Sport"]])
        #expect(model.packs == ["Sport"])
        #expect(
            outcome
                == Batch.Outcome(
                    translations: [["SPORT"]], requests: 1, fallbacks: [0], runRequests: 1))
    }

    @Test func theUnitsOfAFailedPackAreRetriedAlone() async throws {
        let model = Model()
        model.answerPack = { source in
            if String(source.characters).contains(Packer.separator) { throw Failure.pack }
            return Model.upperCased(source)
        }
        let outcome = try await model.translate([["Les ", "mer"], ["Sport"]])
        #expect(model.packs == ["Les mer; Sport", "Les mer", "Sport"])
        #expect(
            outcome
                == Batch.Outcome(
                    translations: [["LES ", "MER"], ["SPORT"]], requests: 3, retried: [0, 1]))
    }

    @Test func unitsThatFailAloneTooGoRunByRunOnceFailedHasSeenEveryError() async throws {
        let model = Model()
        model.answerPack = { _ in throw Failure.pack }
        var seen: [[Int]] = []
        let outcome = try await model.translate([["Les ", "mer"], ["Sport"]]) { pack, error in
            #expect(error as? Failure == .pack)
            seen.append(pack)
        }
        #expect(seen == [[0, 1], [0], [1]])
        #expect(model.runs == ["Les ", "mer", "Sport"])
        #expect(
            outcome
                == Batch.Outcome(
                    translations: [["LES ", "MER"], ["SPORT"]], requests: 3, retried: [0, 1],
                    fallbacks: [0, 1], runRequests: 3))
    }

    /// Translator throws from `failed` when the languages are not set up.
    @Test func failedEndsTheBatchByThrowing() async throws {
        let model = Model()
        model.answerPack = { _ in throw Failure.pack }
        await #expect(throws: Failure.setup) {
            try await model.translate([[long], ["Sport"]]) { (_, _) throws(Failure) in
                throw .setup
            }
        }
        #expect(model.packs == [long])
        #expect(model.runs.isEmpty)
    }

    /// Run by run, runs without words are not sent, and a run whose request fails
    /// keeps its Norwegian.
    @Test func runByRunSkipsRunsWithoutWordsAndKeepsTheOnesThatFail() async throws {
        let model = Model()
        model.answerPack = { _ in nil }
        model.answerRun = { run in
            if run == "saken" { throw Failure.run }
            return run.uppercased()
        }
        let outcome = try await model.translate([["Les mer", " – ", "saken"]])
        #expect(model.runs == ["Les mer", "saken"])
        #expect(
            outcome
                == Batch.Outcome(
                    translations: [["LES MER", " – ", "saken"]], requests: 1, fallbacks: [0],
                    runRequests: 2, untranslated: 1))
    }

    /// On its own, a run comes back without the space that separates it from the runs
    /// beside it. The content script doesn't put it back (#16).
    @Test func runByRunKeepsTheSpaceAtEachRunsEdges() async throws {
        let model = Model()
        model.answerPack = { _ in nil }
        model.answerRun = { $0.trimmingCharacters(in: .whitespaces).uppercased() }
        let outcome = try await model.translate([["Les ", "mer", " om ", "saken", "."]])
        #expect(outcome.translations == [["LES ", "MER", " OM ", "SAKEN", "."]])
    }

    /// Only a run translated on its own gets its Norwegian's space. In a whole unit it
    /// could end up before a comma: "In 2022 , Torghatten signed" (#16).
    @Test func aWholeUnitKeepsTheModelsSpacing() async throws {
        let model = Model()
        model.answerPack = { _ in
            response([("In 2022", tag(0, 0)), (", Torghatten signed ", tag(0, 1))])
        }
        let outcome = try await model.translate([["I 2022 ", "signerte Torghatten"]])
        #expect(outcome.translations == [["In 2022", ", Torghatten signed "]])
    }
}
