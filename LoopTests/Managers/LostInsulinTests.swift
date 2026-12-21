//
//  LostInsulinTests.swift
//  LoopTests
//

import XCTest
import HealthKit
import LoopAlgorithm
import LoopKit
@testable import Loop
@testable import LoopCore

/// An insulin model with a fixed share of the effect remaining, so expected numbers are easy to compute.
private struct FixedInsulinModel: LoopAlgorithm.InsulinModel {
    let remaining: Double
    func percentEffectRemaining(at time: TimeInterval) -> Double { remaining }
    var effectDuration: TimeInterval { .hours(6) }
    var delay: TimeInterval { .minutes(10) }
}

/// An insulin model whose effect runs off in a straight line, so the share shown grows with the age of the dose:
/// at an age of `t` it is `t / duration`. Lets a test say how old a dose has to be to count.
private struct LinearInsulinModel: LoopAlgorithm.InsulinModel {
    let duration: TimeInterval
    func percentEffectRemaining(at time: TimeInterval) -> Double { max(0, 1 - time / duration) }
    var effectDuration: TimeInterval { duration }
    var delay: TimeInterval { .minutes(10) }
}

/// Records the ages the share shown is asked for, to pin down what the estimate measures from.
private final class RecordingInsulinModel: LoopAlgorithm.InsulinModel {
    let remaining: Double
    private(set) var asked: [TimeInterval] = []

    init(remaining: Double) {
        self.remaining = remaining
    }

    func percentEffectRemaining(at time: TimeInterval) -> Double {
        asked.append(time)
        return remaining
    }

    var effectDuration: TimeInterval { .hours(6) }
    var delay: TimeInterval { .minutes(10) }
}

private final class StubDoseStore: DoseStoreProtocol {
    var doses: [DoseEntry] = []
    var requested: (start: Date, end: Date?)?

    func getNormalizedDoseEntries(start: Date, end: Date?) async throws -> [DoseEntry] {
        requested = (start, end)
        return doses
    }

    func addDoses(_ doses: [DoseEntry], from device: HKDevice?) async throws {}

    var lastReservoirValue: ReservoirValue?
    var lastAddedPumpData = Date(timeIntervalSince1970: 42)
}

final class LostInsulinTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_699_920_000)

    private func units(_ value: Double) -> LoopQuantity {
        LoopQuantity(unit: .internationalUnit, doubleValue: value)
    }

    private func unitsValue(_ quantity: LoopQuantity?) -> Double? {
        quantity?.doubleValue(for: .internationalUnit)
    }

    private func perMinute(_ value: Double) -> LoopQuantity {
        LoopQuantity(unit: .milligramsPerDeciliterPerMinute, doubleValue: value)
    }

    private func minutesAgo(_ minutes: Double) -> Date {
        now.addingTimeInterval(-minutes * 60)
    }

    /// Five-minute rates ending now, oldest first.
    private func rates(_ values: [Double]) -> [InsulinEffectMonitorInput.Rate] {
        values.enumerated().map { index, rate in
            let end = now.addingTimeInterval(-Double(values.count - 1 - index) * 300)
            return InsulinEffectMonitorInput.Rate(start: end.addingTimeInterval(-300), end: end, rate: perMinute(rate))
        }
    }

    private func bolus(_ value: Double, minutesAgo minutes: Double) -> InsulinEffectMonitorInput.Delivery {
        let date = minutesAgo(minutes)
        return InsulinEffectMonitorInput.Delivery(start: date, end: date, units: units(value))
    }

    /// The candidate pool for a leak that began `minutes` ago. The default model ignores the age of a dose, so
    /// every dose clears the minimum share shown unless a test says otherwise.
    private func candidates(
        lostFrom minutes: Double,
        deliveries: [InsulinEffectMonitorInput.Delivery],
        model: LoopAlgorithm.InsulinModel = FixedInsulinModel(remaining: 0.6)
    ) -> [LostInsulinEntry.Portion] {
        LostInsulinEstimator.candidatePortions(
            lostFrom: minutesAgo(minutes), deliveries: deliveries, insulinModel: model, now: now
        )
    }

    private func estimate(
        counteraction: [Double],
        carbEffect: [Double]? = nil,
        remaining: Double = 0.6,
        model: LoopAlgorithm.InsulinModel? = nil,
        deliveries: [InsulinEffectMonitorInput.Delivery]? = nil,
        activeInsulin: Double = 10,
        maxBolus: Double = 10
    ) -> LostInsulinEstimate? {
        LostInsulinEstimator.estimate(
            counteraction: rates(counteraction),
            carbEffects: rates(carbEffect ?? Array(repeating: 1, count: counteraction.count)),
            latest: now,
            insulinSensitivity: LoopQuantity(unit: .milligramsPerDeciliterPerInternationalUnit, doubleValue: 40),
            insulinModel: model ?? FixedInsulinModel(remaining: remaining),
            deliveries: deliveries ?? [bolus(10, minutesAgo: 90)],
            activeInsulin: units(activeInsulin),
            maxBolus: units(maxBolus),
            now: now
        )
    }

    // MARK: - Estimate

    func testEstimateIsTheMissingEffectOverTheShareShown() throws {
        // 2 mg/dL/min beyond the carbs for 60 min = 120 mg/dL; at 40 mg/dL/U that is 3 U of missing effect,
        // and 40 % of a dose has shown, so 7.5 U of delivered insulin account for it.
        let result = try XCTUnwrap(estimate(counteraction: Array(repeating: 3, count: 12)))
        XCTAssertEqual(try XCTUnwrap(unitsValue(result.units)), 7.5, accuracy: 1e-9)
    }

    func testEstimateSitsAtTheTimeTheInsulinWasDelivered() throws {
        let result = try XCTUnwrap(estimate(counteraction: Array(repeating: 3, count: 12)))
        // The rise began 60 min ago, but the insulin that can have leaked was given 90 min ago
        XCTAssertEqual(result.date, minutesAgo(60))
        XCTAssertEqual(result.portions.map(\.date), [minutesAgo(90)])
    }

    func testTheShareShownIsMeasuredFromTheDelivery() throws {
        let model = RecordingInsulinModel(remaining: 0.6)
        _ = LostInsulinEstimator.estimate(
            counteraction: rates(Array(repeating: 3, count: 12)),
            carbEffects: rates(Array(repeating: 1, count: 12)),
            latest: now,
            insulinSensitivity: LoopQuantity(unit: .milligramsPerDeciliterPerInternationalUnit, doubleValue: 40),
            insulinModel: model,
            deliveries: [bolus(10, minutesAgo: 90)],
            activeInsulin: units(10),
            maxBolus: units(10),
            now: now
        )
        // The age of the dose, not the age of the rise — asked once to judge whether the dose has shown enough
        // to count at all, then again for the share it has shown
        XCTAssertEqual(model.asked, [.minutes(90), .minutes(90)])
    }

    func testCarbEffectIsSubtractedIntervalByInterval() throws {
        // The older half is fully explained by the carbs of that time, so the rise starts 30 min ago:
        // 3 mg/dL/min for 30 min = 90 mg/dL = 2.25 U missing, over the 40 % shown = 5.625, rounded down.
        let result = try XCTUnwrap(estimate(
            counteraction: Array(repeating: 3, count: 12),
            carbEffect: Array(repeating: 3, count: 6) + Array(repeating: 0, count: 6)
        ))
        XCTAssertEqual(result.date, minutesAgo(30))
        XCTAssertEqual(try XCTUnwrap(unitsValue(result.units)), 5.6, accuracy: 1e-9)
    }

    func testNoEstimateWhileTheCarbsExplainTheLatestRate() {
        XCTAssertNil(estimate(
            counteraction: Array(repeating: 3, count: 12),
            carbEffect: Array(repeating: 1, count: 11) + [3]
        ))
    }

    func testNoEstimateWhenTheDeliveredInsulinCannotAccountForTheRise() {
        // 3 U of missing effect at 40 % shown needs 7.5 U; only 2 U were delivered
        XCTAssertNil(estimate(counteraction: Array(repeating: 3, count: 12), deliveries: [bolus(2, minutesAgo: 90)]))
        XCTAssertNil(estimate(counteraction: Array(repeating: 3, count: 12), deliveries: []))
    }

    /// A leak loses the same share of everything that runs through it, so two equal doses give up equal amounts.
    /// The youngest is not emptied before the next is touched.
    func testEstimateSpreadsTheLossOverEveryDose() throws {
        let deliveries = [bolus(6, minutesAgo: 100), bolus(6, minutesAgo: 20)]
        let result = try XCTUnwrap(estimate(counteraction: Array(repeating: 3, count: 12), deliveries: deliveries))
        XCTAssertEqual(try XCTUnwrap(unitsValue(result.units)), 7.5, accuracy: 1e-9)
        XCTAssertEqual(result.portions.map(\.date), [minutesAgo(20), minutesAgo(100)])
        // 7.5 of the 12 U delivered is 62.5 % of each dose
        XCTAssertEqual(result.portions.count, 2)
        for portion in result.portions {
            XCTAssertEqual(portion.units, 3.75, accuracy: 1e-9)
        }
    }

    /// The share is read from the whole pool at once. Emptying the youngest dose first books more, because that
    /// dose has shown the least and it therefore takes the most units of it to explain anything.
    func testTheLossIsTheSameShareOfEveryDoseWhateverTheirAges() throws {
        // A share of `age / 360 min`: 1/6 at 60 min, 1/2 at 180 min. The pool would have shown 4/6 + 2 = 2.667 U,
        // so 1.5 U of missing effect is a share of 0.5625, and 0.5625 of the 8 U delivered is 4.5 U.
        // Emptying the youngest first would take all 4 U of it plus 1.667 U of the older dose: 5.65 U.
        let model = LinearInsulinModel(duration: .hours(6))
        let deliveries = [bolus(4, minutesAgo: 60), bolus(4, minutesAgo: 180)]
        let result = try XCTUnwrap(estimate(
            counteraction: Array(repeating: 2, count: 12), model: model, deliveries: deliveries
        ))
        XCTAssertEqual(try XCTUnwrap(unitsValue(result.units)), 4.5, accuracy: 1e-9)
        XCTAssertEqual(result.portions.map(\.date), [minutesAgo(60), minutesAgo(180)])
        XCTAssertEqual(result.portions.count, 2)
        for portion in result.portions {
            XCTAssertEqual(portion.units, 2.25, accuracy: 1e-9)
        }
    }

    func testEstimateLeavesOutInsulinOutsideTheDeliveryWindow() {
        // The rise starts 60 min ago, so only insulin from 240 min ago counts; this one is older
        XCTAssertNil(estimate(counteraction: Array(repeating: 3, count: 12), deliveries: [bolus(10, minutesAgo: 241)]))
    }

    func testEstimateLeavesOutLossAlreadyBooked() {
        // 7.5 U would account for the rise, and 10 U were delivered — but 3 U of it are already booked as lost,
        // so the 7 U left cannot account for it any more and nothing is offered a second time.
        let deliveries = [bolus(10, minutesAgo: 90), bolus(-3, minutesAgo: 90)]
        XCTAssertNil(estimate(counteraction: Array(repeating: 3, count: 12), deliveries: deliveries))
        XCTAssertEqual(candidates(lostFrom: 60, deliveries: deliveries).map(\.units), [7])
    }

    /// A correction given moments ago is the youngest insulin there is, so it would be taken first — and since it
    /// has shown almost nothing, it would add its full amount to the estimate against almost no evidence. It must
    /// leave the estimate exactly as it was.
    func testACorrectionJustGivenDoesNotRaiseTheEstimate() throws {
        // A share of `age / 360 min`: the 120-minute-old bolus has shown a third of its effect, so 9 U of it
        // account for the 3 U of missing effect. The 5-minute-old correction has shown 1.4 % and is no candidate.
        let model = LinearInsulinModel(duration: .hours(6))
        let rise = Array(repeating: 3.0, count: 12)
        let before = try XCTUnwrap(estimate(
            counteraction: rise, model: model,
            deliveries: [bolus(12, minutesAgo: 120)], activeInsulin: 20, maxBolus: 20
        ))
        let after = try XCTUnwrap(estimate(
            counteraction: rise, model: model,
            // The correction raises insulin on board as well, which lifts the cap the estimate is held to
            deliveries: [bolus(12, minutesAgo: 120), bolus(2, minutesAgo: 5)], activeInsulin: 22, maxBolus: 20
        ))
        XCTAssertEqual(try XCTUnwrap(unitsValue(before.units)), 9, accuracy: 1e-9)
        XCTAssertEqual(try XCTUnwrap(unitsValue(after.units)), try XCTUnwrap(unitsValue(before.units)), accuracy: 1e-9)
        XCTAssertEqual(after.portions.map(\.date), [minutesAgo(120)])
    }

    /// Insulin that has already acted cannot be made up for now, so the estimate never exceeds what is still active.
    func testEstimateIsCappedByInsulinOnBoard() throws {
        let result = try XCTUnwrap(estimate(counteraction: Array(repeating: 3, count: 12), activeInsulin: 3))
        XCTAssertEqual(try XCTUnwrap(unitsValue(result.units)), 3, accuracy: 1e-9)
        XCTAssertEqual(result.portions.map(\.units), [3])
    }

    func testNoEstimateWithoutInsulinOnBoard() {
        XCTAssertNil(estimate(counteraction: Array(repeating: 3, count: 12), activeInsulin: 0))
        XCTAssertNil(estimate(counteraction: Array(repeating: 3, count: 12), activeInsulin: -1))
    }

    func testEstimateIsCappedByMaxBolus() throws {
        let result = try XCTUnwrap(estimate(counteraction: Array(repeating: 3, count: 12), maxBolus: 4))
        XCTAssertEqual(try XCTUnwrap(unitsValue(result.units)), 4, accuracy: 1e-9)
    }

    func testEstimateRoundsDownToTwentiethsAndNeedsATenth() throws {
        // 1 mg/dL/min beyond the carbs for 5 min, all of it shown: 5 / 40 = 0.125 U
        let small = try XCTUnwrap(estimate(counteraction: [2], remaining: 0))
        XCTAssertEqual(try XCTUnwrap(unitsValue(small.units)), 0.1, accuracy: 1e-9)
        // 0.0875 U is below a tenth
        XCTAssertNil(estimate(counteraction: [1.7], remaining: 0))
    }

    // MARK: - Candidates

    func testALastingDoseIsSlicedAtItsDeliveryTimes() {
        let basal = InsulinEffectMonitorInput.Delivery(start: minutesAgo(20), end: now, units: units(1))
        let slices = basal.slices(from: minutesAgo(30), to: now)
        XCTAssertEqual(slices.map(\.date), [minutesAgo(20), minutesAgo(15), minutesAgo(10), minutesAgo(5)])
        XCTAssertEqual(slices.reduce(0) { $0 + $1.units }, 1, accuracy: 1e-9)
    }

    func testALastingDoseIsClippedToTheWindow() {
        let basal = InsulinEffectMonitorInput.Delivery(start: minutesAgo(60), end: now, units: units(1))
        let slices = basal.slices(from: minutesAgo(30), to: now)
        XCTAssertEqual(slices.reduce(0) { $0 + $1.units }, 0.5, accuracy: 1e-9)
        XCTAssertEqual(slices.first?.date, minutesAgo(30))
    }

    func testCandidatesAreYoungestFirstAndWithinTheWindow() {
        let deliveries = [bolus(1, minutesAgo: 260), bolus(2, minutesAgo: 100), bolus(3, minutesAgo: 10)]
        let pool = candidates(lostFrom: 60, deliveries: deliveries)
        // The window reaches 3 h before the leak, which began 60 min ago, so the 260-minute-old bolus is out
        XCTAssertEqual(pool.map(\.date), [minutesAgo(10), minutesAgo(100)])
        XCTAssertEqual(pool.map(\.units), [3, 2])
    }

    /// Nothing has been observed yet about insulin that has barely begun to act, so it is no candidate. Without
    /// this, a correction just given would be the first thing a booking cancels: it is the youngest insulin there is.
    func testCandidatesLeaveOutInsulinThatHasNotShownEnoughYet() {
        // A share of `age / 360 min`, so the 5 % minimum is reached at 18 minutes
        let model = LinearInsulinModel(duration: .hours(6))
        let deliveries = [bolus(1, minutesAgo: 30), bolus(2, minutesAgo: 20), bolus(3, minutesAgo: 5)]
        let pool = candidates(lostFrom: 60, deliveries: deliveries, model: model)
        XCTAssertEqual(pool.map(\.date), [minutesAgo(20), minutesAgo(30)])
        XCTAssertEqual(pool.map(\.units), [2, 1])
    }

    /// A lasting dose is sliced, and the slices are judged one by one: the older part of a temp basal still running
    /// counts while its last few minutes do not.
    func testOnlyTheOlderSlicesOfALastingDoseCount() {
        let model = LinearInsulinModel(duration: .hours(6))
        let basal = InsulinEffectMonitorInput.Delivery(start: minutesAgo(40), end: now, units: units(8))
        let pool = candidates(lostFrom: 60, deliveries: [basal], model: model)
        // Slices start every 5 min from 40 min ago; those younger than 18 min are out
        XCTAssertEqual(pool.map(\.date), [minutesAgo(20), minutesAgo(25), minutesAgo(30), minutesAgo(35), minutesAgo(40)])
        XCTAssertEqual(pool.reduce(0) { $0 + $1.units }, 5, accuracy: 1e-9)
    }

    /// Loss booked earlier must come off the dose it was booked from. Deducting it from the youngest insulin
    /// instead would cancel a dose that only arrived after the booking, and leave the booked dose bookable twice.
    func testLossAlreadyBookedComesOffTheDoseItWasBookedFrom() {
        let deliveries = [
            bolus(4, minutesAgo: 90),
            // 2 U of that bolus already booked as lost
            bolus(-2, minutesAgo: 90),
            // and a correction given after the booking
            bolus(1, minutesAgo: 40)
        ]
        let pool = candidates(lostFrom: 60, deliveries: deliveries)
        XCTAssertEqual(pool.map(\.date), [minutesAgo(40), minutesAgo(90)])
        XCTAssertEqual(pool.map(\.units), [1, 2])
    }

    /// The window start can cut a lasting dose's first slice at a different point than it did when the booking was
    /// made, so a booked amount can find no portion at its time. It must still come off, or the same insulin could
    /// be booked a second time.
    func testLossBookedAtATimeNoLongerInThePoolStillComesOff() {
        let deliveries = [bolus(4, minutesAgo: 90), bolus(-2, minutesAgo: 95), bolus(1, minutesAgo: 40)]
        let pool = candidates(lostFrom: 60, deliveries: deliveries)
        XCTAssertEqual(pool.reduce(0) { $0 + $1.units }, 3, accuracy: 1e-9)
    }

    func testDroppingBookedPortionsMatchesWithinASecond() {
        let portions = [
            LostInsulinEntry.Portion(date: minutesAgo(20), units: 2),
            LostInsulinEntry.Portion(date: minutesAgo(40), units: 2)
        ]
        // Half a second off is the same delivery; a minute off is not
        let near = LostInsulinEstimator.dropping(
            [LostInsulinEntry.Portion(date: minutesAgo(40).addingTimeInterval(0.5), units: 1)], from: portions
        )
        XCTAssertEqual(near.map(\.date), [minutesAgo(20), minutesAgo(40)])
        XCTAssertEqual(near.map(\.units), [2, 1])
        // Unmatched, so it comes off the youngest end instead
        let far = LostInsulinEstimator.dropping(
            [LostInsulinEntry.Portion(date: minutesAgo(41), units: 1)], from: portions
        )
        XCTAssertEqual(far.map(\.date), [minutesAgo(20), minutesAgo(40)])
        XCTAssertEqual(far.map(\.units), [1, 2])
    }

    func testSpreadTakesTheSameShareOfEveryPortion() {
        let portions = [
            LostInsulinEntry.Portion(date: minutesAgo(10), units: 3),
            LostInsulinEntry.Portion(date: minutesAgo(20), units: 1)
        ]
        let half = LostInsulinEstimator.spread(2, over: portions)
        XCTAssertEqual(half.map(\.date), [minutesAgo(10), minutesAgo(20)])
        XCTAssertEqual(half.map(\.units), [1.5, 0.5])
        XCTAssertEqual(LostInsulinEstimator.spread(0, over: portions), [])
        XCTAssertEqual(LostInsulinEstimator.spread(2, over: []), [])
        // Never more than a time delivered, so insulin on board cannot be driven below zero
        XCTAssertEqual(LostInsulinEstimator.spread(99, over: portions).map(\.units), [3, 1])
    }

    /// A rise that not even the total loss of every candidate would show is not a leak.
    func testNoUnitsAreLostWhenTheWholePoolCannotShowTheMissingEffect() throws {
        let model = FixedInsulinModel(remaining: 0.6)
        let portions = [LostInsulinEntry.Portion(date: minutesAgo(60), units: 2)]
        // 2 U at a shown share of 40 % would show 0.8 U of effect
        XCTAssertEqual(
            try XCTUnwrap(LostInsulinEstimator.unitsLost(explaining: 0.4, from: portions, insulinModel: model, now: now)),
            1, accuracy: 1e-9
        )
        XCTAssertEqual(
            try XCTUnwrap(LostInsulinEstimator.unitsLost(explaining: 0.8, from: portions, insulinModel: model, now: now)),
            2, accuracy: 1e-9
        )
        XCTAssertNil(LostInsulinEstimator.unitsLost(explaining: 0.81, from: portions, insulinModel: model, now: now))
        XCTAssertNil(LostInsulinEstimator.unitsLost(explaining: 1, from: [], insulinModel: model, now: now))
    }

    // MARK: - Entry

    func testEntryIsOneNegativeBolusPerDeliveryTime() {
        let entry = LostInsulinEntry(
            id: UUID(),
            date: minutesAgo(60),
            portions: [
                LostInsulinEntry.Portion(date: minutesAgo(20), units: 0.6),
                LostInsulinEntry.Portion(date: minutesAgo(100), units: 0.25)
            ],
            insulinType: .novolog,
            isAutomatic: true,
            bookedDate: now
        )
        XCTAssertEqual(unitsValue(entry.units), 0.85)
        let doses = entry.doseEntries
        XCTAssertEqual(doses.count, 2)
        XCTAssertEqual(doses.map(\.startDate), [minutesAgo(20), minutesAgo(100)])
        XCTAssertEqual(doses.map(\.endDate), [minutesAgo(20), minutesAgo(100)])
        XCTAssertEqual(doses.map(\.volume), [-0.6, -0.25])
        XCTAssertTrue(doses.allSatisfy { $0.type == .bolus && $0.automatic == false && $0.isLostInsulin })
        XCTAssertEqual(Set(doses.compactMap(\.syncIdentifier)).count, 2)
        XCTAssertTrue(doses.allSatisfy { $0.syncIdentifier?.hasPrefix(LostInsulinEntry.syncIdentifierPrefix) ?? false })
        XCTAssertFalse(DoseEntry(type: .bolus, startDate: now, value: 1, unit: .units).isLostInsulin)
    }

    func testAnEntryWrittenBeforePortionsDecodesAsOnePortionAtItsDate() throws {
        let stored = """
        {"id":"\(UUID().uuidString)","date":\(minutesAgo(60).timeIntervalSinceReferenceDate),"units":0.5,\
        "isAutomatic":false,"bookedDate":\(now.timeIntervalSinceReferenceDate)}
        """.data(using: .utf8)!
        let entry = try JSONDecoder().decode(LostInsulinEntry.self, from: stored)
        XCTAssertEqual(entry.portions, [LostInsulinEntry.Portion(date: minutesAgo(60), units: 0.5)])
        XCTAssertEqual(unitsValue(entry.units), 0.5)
    }

    /// The reason an entry's portions carry their own times: subtracted where the insulin was delivered, each
    /// negative decays in step with the dose it cancels and can never outrun it. Dated at the leak instead — well
    /// after the delivery — it outlives that dose and digs insulin on board below zero.
    func testInsulinOnBoardNeverGoesBelowZeroWhenPortionsSitAtTheDelivery() {
        let model = LoopAlgorithm.ExponentialInsulinModelPreset.rapidActingAdult
        let older = minutesAgo(180)
        let younger = minutesAgo(100)
        let entry = LostInsulinEntry(
            id: UUID(),
            // The leak is taken to have started long after both doses were delivered
            date: minutesAgo(60),
            portions: [
                LostInsulinEntry.Portion(date: younger, units: 1.5),
                LostInsulinEntry.Portion(date: older, units: 0.65)
            ],
            insulinType: .novolog,
            isAutomatic: true,
            bookedDate: now
        )
        func dose(_ volume: Double, at date: Date) -> LoopAlgorithm.BasalRelativeDose {
            LoopAlgorithm.BasalRelativeDose(type: .bolus, startDate: date, endDate: date, volume: volume, insulinModel: model)
        }
        let delivered = [dose(5, at: older), dose(1.5, at: younger)]

        // The negative boluses the entry actually produces sit at the deliveries, not at the leak
        XCTAssertEqual(entry.doseEntries.map(\.startDate), [younger, older])
        XCTAssertEqual(entry.doseEntries.map(\.volume), [-1.5, -0.65])

        let asBooked = delivered + entry.doseEntries.map { dose($0.volume, at: $0.startDate) }
        // Dating every portion at the leak instead, the amounts unchanged
        let datedAtTheLeak = delivered + entry.portions.map { dose(-$0.units, at: entry.date) }

        var wentNegativeWhenDatedAtTheLeak = false
        for minutes in stride(from: 0.0, through: 480, by: 15) {
            let time = older.addingTimeInterval(.minutes(minutes))
            XCTAssertGreaterThanOrEqual(asBooked.insulinOnBoard(at: time), -1e-9, "at \(minutes) min")
            if datedAtTheLeak.insulinOnBoard(at: time) < -1e-9 {
                wentNegativeWhenDatedAtTheLeak = true
            }
        }
        XCTAssertTrue(wentNegativeWhenDatedAtTheLeak, "dating the portions at the leak should dig insulin on board negative")
    }

    func testLostInsulinIsLeftOutOfInsulinOnBoard() {
        let deliveredAt = minutesAgo(90)
        let doses = [
            LoopAlgorithm.BasalRelativeDose(type: .bolus, startDate: deliveredAt, endDate: deliveredAt, volume: 2),
            LoopAlgorithm.BasalRelativeDose(type: .bolus, startDate: deliveredAt, endDate: deliveredAt, volume: -0.5)
        ]
        let oneUnit = [LoopAlgorithm.BasalRelativeDose(type: .bolus, startDate: deliveredAt, endDate: deliveredAt, volume: 1)]
        XCTAssertEqual(doses.insulinOnBoard(at: now), 1.5 * oneUnit.insulinOnBoard(at: now), accuracy: 1e-9)
    }

    // MARK: - Monitor

    private func monitorInput(counteraction rate: Double, discrepancy: Double, carbsOnBoard: Double = 0) -> InsulinEffectMonitorInput {
        let values = Array(repeating: 150.0, count: 8) + [155, 160, 165]
        let readings = values.enumerated().map { index, value in
            InsulinEffectMonitorInput.Reading(date: now.addingTimeInterval(-Double(values.count - 1 - index) * 300), glucose: LoopQuantity(unit: .milligramsPerDeciliter, doubleValue: value), trendRate: nil)
        }
        return InsulinEffectMonitorInput(
            now: now,
            readings: readings,
            counteraction: rates(Array(repeating: rate, count: 13)),
            carbEffects: rates(Array(repeating: 0, count: 13)),
            discrepancies: [InsulinEffectMonitorInput.Change(end: now, change: LoopQuantity(unit: .milligramsPerDeciliter, doubleValue: discrepancy))],
            insulinOnBoard: units(2),
            carbsOnBoard: LoopQuantity(unit: .gram, doubleValue: carbsOnBoard),
            insulinSensitivity: LoopQuantity(unit: .milligramsPerDeciliterPerInternationalUnit, doubleValue: 40),
            deliveries: [bolus(10, minutesAgo: 120)],
            maxBolus: units(10),
            insulinModel: FixedInsulinModel(remaining: 0.5)
        )
    }

    func testMonitorEstimatesLostInsulinAtAttention() throws {
        let result = InsulinEffectMonitor.assess(monitorInput(counteraction: 3, discrepancy: 40), settings: InsulinEffectMonitorSettings())
        XCTAssertEqual(result.level, .attention)
        let lost = try XCTUnwrap(result.lostInsulin)
        // 3 mg/dL/min for 65 min, nothing explained by carbs: 195 mg/dL, 4.875 U missing effect; at half the
        // effect shown that needs 9.75 U of the 10 U delivered, capped at the 2 U still active
        XCTAssertEqual(try XCTUnwrap(unitsValue(lost.units)), 2, accuracy: 1e-9)
        XCTAssertEqual(lost.portions.map(\.date), [minutesAgo(120)])
    }

    func testMonitorEstimatesLostInsulinWhileOnlyWatching() throws {
        let result = InsulinEffectMonitor.assess(monitorInput(counteraction: 3, discrepancy: 0), settings: InsulinEffectMonitorSettings())
        XCTAssertEqual(result.level, .watch)
        XCTAssertNotNil(result.lostInsulin)
    }

    func testMonitorDoesNotEstimateWhenAllIsAsExpected() {
        let result = InsulinEffectMonitor.assess(monitorInput(counteraction: 0, discrepancy: 0), settings: InsulinEffectMonitorSettings())
        XCTAssertEqual(result.level, .normal)
        XCTAssertNil(result.lostInsulin)
    }

    func testMonitorDoesNotEstimateWithCarbsOnBoard() {
        let result = InsulinEffectMonitor.assess(monitorInput(counteraction: 3, discrepancy: 40, carbsOnBoard: 5.1), settings: InsulinEffectMonitorSettings())
        XCTAssertTrue(result.level.isWarning)
        XCTAssertNil(result.lostInsulin)
    }

    func testEstimateIsDroppedWhileTheLevelIsHeldBack() throws {
        let input = monitorInput(counteraction: 3, discrepancy: 40)
        let settings = InsulinEffectMonitorSettings()
        let first = InsulinEffectMonitor.assess(input, settings: settings)
        XCTAssertNotNil(first.lostInsulin)

        // First evaluation of the rise: nothing held the level yet, so the screen still reads normal
        let held = InsulinEffectMonitor.persisting(first, after: nil)
        XCTAssertEqual(held.level, .normal)
        XCTAssertNil(held.lostInsulin)

        // Second evaluation, with the first one's signal behind it
        let shown = InsulinEffectMonitor.persisting(first, after: held)
        XCTAssertEqual(shown.level, .attention)
        XCTAssertNotNil(shown.lostInsulin)
    }

    // MARK: - Automatic booking

    private var automaticSettings: InsulinEffectMonitorSettings {
        var settings = InsulinEffectMonitorSettings()
        settings.automaticBookingEnabled = true
        return settings
    }

    private func assessment(
        signals: Set<InsulinEffectAssessment.Signal> = [.correctionNotWorking],
        level: InsulinEffectLevel = .attention,
        glucose: Double = 200,
        estimate: Double? = 2
    ) -> InsulinEffectAssessment {
        var assessment = InsulinEffectAssessment(level: level, signalLevel: level, signals: signals, date: now)
        assessment.glucose = LoopQuantity(unit: .milligramsPerDeciliter, doubleValue: glucose)
        assessment.lostInsulin = estimate.map {
            LostInsulinEstimate(date: minutesAgo(60), portions: [LostInsulinEntry.Portion(date: minutesAgo(80), units: $0)])
        }
        return assessment
    }

    private func entry(_ value: Double, bookedMinutesAgo minutes: Double, isAutomatic: Bool = true) -> LostInsulinEntry {
        LostInsulinEntry(
            id: UUID(),
            date: minutesAgo(minutes + 60),
            portions: [LostInsulinEntry.Portion(date: minutesAgo(minutes + 80), units: value)],
            insulinType: .novolog,
            isAutomatic: isAutomatic,
            bookedDate: minutesAgo(minutes)
        )
    }

    private func autoUnits(_ assessment: InsulinEffectAssessment, settings: InsulinEffectMonitorSettings? = nil, booked: [LostInsulinEntry] = []) -> Double? {
        unitsValue(LostInsulinAutoBooking.units(for: assessment, settings: settings ?? automaticSettings, booked: booked, now: now))
    }

    func testAutomaticBookingIsOffByDefault() {
        XCTAssertFalse(InsulinEffectMonitorSettings().automaticBookingEnabled)
        XCTAssertNil(autoUnits(assessment(), settings: InsulinEffectMonitorSettings()))
    }

    /// The other signal combinations also fit an under-bolused meal, where the insulin on board is real.
    /// The 2 U estimate comes out as the 1.5 U a single booking may take.
    func testAutomaticBookingNeedsACorrectionThatIsNotWorking() {
        XCTAssertEqual(autoUnits(assessment()), 1.5)
        XCTAssertNil(autoUnits(assessment(signals: [.fastRise, .aboveForecast])))
        XCTAssertNil(autoUnits(assessment(signals: [.unexplainedRise, .aboveForecast])))
    }

    func testAutomaticBookingNeedsAnEstimate() {
        XCTAssertNil(autoUnits(assessment(estimate: nil)))
    }

    func testAutomaticBookingNeedsTheGlucoseThreshold() {
        XCTAssertEqual(autoUnits(assessment(glucose: 180)), 1.5)
        XCTAssertNil(autoUnits(assessment(glucose: 179)))
    }

    func testAutomaticBookingIsCappedPerBooking() {
        XCTAssertEqual(autoUnits(assessment(estimate: 4)), 1.5)
    }

    func testAutomaticBookingWaitsAfterAnyBooking() {
        XCTAssertNil(autoUnits(assessment(), booked: [entry(0.5, bookedMinutesAgo: 29)]))
        XCTAssertEqual(autoUnits(assessment(), booked: [entry(0.5, bookedMinutesAgo: 31)]), 1.5)
    }

    func testAutomaticBookingIsCappedPerPeriodCountingManualBookings() {
        let booked = [entry(1, bookedMinutesAgo: 60), entry(1.4, bookedMinutesAgo: 90, isAutomatic: false)]
        // 3 U less the 2.4 U booked; the subtraction leaves the usual binary remainder.
        XCTAssertEqual(autoUnits(assessment(), booked: booked) ?? .nan, 0.6, accuracy: 1e-9)
        let exhausted = booked + [entry(0.6, bookedMinutesAgo: 120)]
        XCTAssertNil(autoUnits(assessment(), booked: exhausted))
    }

    func testAutomaticBookingNeedsTheMonitorOn() {
        var settings = automaticSettings
        settings.isEnabled = false
        XCTAssertNil(autoUnits(assessment(), settings: settings))
    }

    // MARK: - Adjusted dose store

    func testAdjustedStoreAddsLostInsulinInDateOrder() async throws {
        let defaults = try XCTUnwrap(UserDefaults(suiteName: #function))
        defaults.removePersistentDomain(forName: #function)
        let lostStore = LostInsulinStore(defaults: defaults)
        // Two portions, one in the requested range and one before it
        let spread = LostInsulinEntry(
            id: UUID(),
            date: minutesAgo(60),
            portions: [
                LostInsulinEntry.Portion(date: minutesAgo(120), units: 0.5),
                LostInsulinEntry.Portion(date: minutesAgo(60), units: 0.3)
            ],
            insulinType: nil,
            isAutomatic: false,
            bookedDate: now
        )
        lostStore.add(spread, now: now)

        let base = StubDoseStore()
        base.doses = [
            DoseEntry(type: .bolus, startDate: minutesAgo(150), value: 1, unit: .units),
            DoseEntry(type: .bolus, startDate: minutesAgo(90), value: 2, unit: .units),
            DoseEntry(type: .bolus, startDate: minutesAgo(30), value: 3, unit: .units)
        ]
        let store = LostInsulinAdjustedDoseStore(base: base, lostInsulin: lostStore)

        let doses = try await store.getNormalizedDoseEntries(start: minutesAgo(200), end: nil)
        XCTAssertEqual(doses.map(\.volume), [1, -0.5, 2, -0.3, 3])
        XCTAssertEqual(base.requested?.start, minutesAgo(200))
        XCTAssertEqual(store.lastAddedPumpData, base.lastAddedPumpData)

        // Portions are selected by their own dates, not by the entry's leak time
        let ending = try await store.getNormalizedDoseEntries(start: minutesAgo(200), end: minutesAgo(100))
        XCTAssertEqual(ending.filter(\.isLostInsulin).map(\.volume), [-0.5])
    }

    func testLostInsulinCountsSeparatelyInDailyTotals() {
        let start = minutesAgo(600)
        let model = LoopAlgorithm.ExponentialInsulinModelPreset.rapidActingAdult
        let history = InsulinDeliveryHistory(
            doses: [
                SimpleInsulinDose(deliveryType: .bolus, automatic: false, startDate: minutesAgo(120), endDate: minutesAgo(120), volume: 4, insulinModel: model),
                SimpleInsulinDose(deliveryType: .bolus, automatic: false, startDate: minutesAgo(120), endDate: minutesAgo(120), volume: -1, insulinModel: model)
            ],
            scheduledBasal: [AbsoluteScheduleValue(startDate: start, endDate: now, value: 0)],
            coverageStart: start,
            end: now
        )
        let totals = history.totals(from: start, to: now)
        XCTAssertEqual(totals.manualBolus, 4, accuracy: 1e-9)
        XCTAssertEqual(totals.lost, 1, accuracy: 1e-9)
        XCTAssertEqual(totals.total, 4, accuracy: 1e-9)
        XCTAssertEqual(totals.net, 3, accuracy: 1e-9)
    }

    // MARK: - Store and settings

    func testStoreKeepsEntriesAndDropsOldOnes() throws {
        let defaults = try XCTUnwrap(UserDefaults(suiteName: #function))
        defaults.removePersistentDomain(forName: #function)
        let store = LostInsulinStore(defaults: defaults)
        let old = LostInsulinEntry(
            id: UUID(),
            date: now.addingTimeInterval(-LostInsulinStore.retention - 60),
            portions: [LostInsulinEntry.Portion(date: now.addingTimeInterval(-LostInsulinStore.retention - 60), units: 1)],
            insulinType: nil,
            isAutomatic: false,
            bookedDate: now.addingTimeInterval(-LostInsulinStore.retention)
        )
        store.add(old, now: now.addingTimeInterval(-60))
        let recent = entry(0.5, bookedMinutesAgo: 0)
        store.add(recent, now: now)
        XCTAssertEqual(store.entries, [recent])

        // Read back from UserDefaults
        XCTAssertEqual(LostInsulinStore(defaults: defaults).entries, [recent])

        store.delete(id: recent.id)
        XCTAssertEqual(LostInsulinStore(defaults: defaults).entries, [])
    }

    func testSettingsWithoutLostInsulinKeysDecodeToDefaults() throws {
        let stored = #"{"isEnabled":true,"riseRateThreshold":2,"carbAllowanceMinutes":120}"#.data(using: .utf8)!
        let settings = try JSONDecoder().decode(InsulinEffectMonitorSettings.self, from: stored)
        XCTAssertEqual(settings.riseRateThreshold.doubleValue(for: .milligramsPerDeciliterPerMinute), 2)
        XCTAssertTrue(settings.lostInsulinNotificationsEnabled)
        XCTAssertEqual(settings.lostInsulinNotificationLevel, .watch)
        XCTAssertFalse(settings.automaticBookingEnabled)
        XCTAssertTrue(settings.automaticBookingNotificationsEnabled)
        XCTAssertEqual(unitsValue(settings.automaticBookingMaximumPerBooking), 1.5)
        XCTAssertEqual(unitsValue(settings.automaticBookingMaximumPerPeriod), 3)
        XCTAssertEqual(settings.automaticBookingPeriod.doubleValue(for: .minute), 180)
        XCTAssertEqual(settings.automaticBookingMinimumInterval.doubleValue(for: .minute), 30)
        XCTAssertEqual(settings.automaticBookingMinimumGlucose.doubleValue(for: .milligramsPerDeciliter), 180)
    }

    func testSettingsRoundTrip() throws {
        var settings = InsulinEffectMonitorSettings()
        settings.automaticBookingEnabled = true
        settings.lostInsulinNotificationsEnabled = false
        settings.lostInsulinNotificationLevel = .attention
        settings.automaticBookingMaximumPerBooking = units(1)
        settings.automaticBookingPeriod = LoopQuantity(unit: .minute, doubleValue: 240)
        settings.automaticBookingMinimumGlucose = LoopQuantity(unit: .milligramsPerDeciliter, doubleValue: 200)
        let decoded = try JSONDecoder().decode(InsulinEffectMonitorSettings.self, from: JSONEncoder().encode(settings))
        XCTAssertEqual(decoded, settings)
    }
}
