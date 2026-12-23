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

/// Stands in for LoopDataManager: a fixed loop cycle, and a count of what was booked or deleted.
@MainActor
private final class FakeLostInsulinHost: LostInsulinManagerHost {
    var lostInsulinCycleState: LostInsulinCycleState?
    var pumpInsulinType: InsulinType? = .novolog
    private(set) var changes = 0

    init(_ state: LostInsulinCycleState?) {
        lostInsulinCycleState = state
    }

    func lostInsulinDidChange() async {
        changes += 1
    }
}

/// Records the notifications instead of sending them.
@MainActor
private final class RecordingNotifier: LostInsulinNotifier {
    private(set) var suggested: [Double] = []
    private(set) var reported: [Double] = []

    func suggestBooking(units: LoopQuantity, lostAt date: Date) {
        suggested.append(units.doubleValue(for: .internationalUnit))
    }

    func reportAutomaticBooking(units: LoopQuantity, lostAt date: Date) {
        reported.append(units.doubleValue(for: .internationalUnit))
    }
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

    private func bolus(_ value: Double, minutesAgo minutes: Double) -> LostInsulinDelivery {
        let date = minutesAgo(minutes)
        return LostInsulinDelivery(start: date, end: date, units: units(value))
    }

    /// The candidate pool for a leak that began `minutes` ago. The default model ignores the age of a dose, so
    /// every dose clears the minimum share shown unless a test says otherwise.
    private func candidates(
        lostFrom minutes: Double,
        deliveries: [LostInsulinDelivery],
        model: LoopAlgorithm.InsulinModel = FixedInsulinModel(remaining: 0.6)
    ) -> [LostInsulinEntry.Portion] {
        LostInsulinEstimator.candidatePortions(
            lostFrom: minutesAgo(minutes), deliveries: deliveries, insulinModel: model, now: now
        )
    }

    /// A store of its own per test, empty
    private func emptyStore(_ name: String = #function) throws -> LostInsulinStore {
        let defaults = try XCTUnwrap(UserDefaults(suiteName: name))
        defaults.removePersistentDomain(forName: name)
        return LostInsulinStore(defaults: defaults)
    }

    @MainActor
    private func lostInsulinManager(_ host: FakeLostInsulinHost, store: LostInsulinStore) -> LostInsulinManager {
        let now = self.now
        return LostInsulinManager(store: store, host: host, now: { now })
    }

    /// A 5 U bolus three hours ago and a 1.5 U bolus 100 minutes ago, each with 40 % of its effect shown.
    private func cycleState(activeInsulin: Double = 10, maxBolus: Double = 10) -> LostInsulinCycleState {
        LostInsulinCycleState(
            deliveries: [bolus(5, minutesAgo: 180), bolus(1.5, minutesAgo: 100)],
            insulinModel: FixedInsulinModel(remaining: 0.6),
            activeInsulin: activeInsulin,
            maxBolus: maxBolus
        )
    }

    private func estimate(
        counteraction: [Double],
        carbEffect: [Double]? = nil,
        remaining: Double = 0.6,
        model: LoopAlgorithm.InsulinModel? = nil,
        deliveries: [LostInsulinDelivery]? = nil,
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
        let basal = LostInsulinDelivery(start: minutesAgo(20), end: now, units: units(1))
        let slices = basal.slices(from: minutesAgo(30), to: now)
        XCTAssertEqual(slices.map(\.date), [minutesAgo(20), minutesAgo(15), minutesAgo(10), minutesAgo(5)])
        XCTAssertEqual(slices.reduce(0) { $0 + $1.units }, 1, accuracy: 1e-9)
    }

    func testALastingDoseIsClippedToTheWindow() {
        let basal = LostInsulinDelivery(start: minutesAgo(60), end: now, units: units(1))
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
        let basal = LostInsulinDelivery(start: minutesAgo(40), end: now, units: units(8))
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

    func testSubtractingBookedPortionsMatchesWithinASecond() {
        let portions = [
            LostInsulinEntry.Portion(date: minutesAgo(20), units: 2),
            LostInsulinEntry.Portion(date: minutesAgo(40), units: 2)
        ]
        // Half a second off is the same delivery; a minute off is not
        let near = LostInsulinEstimator.subtractingBooked(
            [LostInsulinEntry.Portion(date: minutesAgo(40).addingTimeInterval(0.5), units: 1)], from: portions
        )
        XCTAssertEqual(near.map(\.date), [minutesAgo(20), minutesAgo(40)])
        XCTAssertEqual(near.map(\.units), [2, 1])
        // Unmatched, so it comes off the youngest end instead
        let far = LostInsulinEstimator.subtractingBooked(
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
    ///
    /// The entry is the one the app books, through `LostInsulinManager.book`, not one built by hand.
    @MainActor
    func testInsulinOnBoardNeverGoesBelowZeroAfterABooking() async throws {
        let model = LoopAlgorithm.ExponentialInsulinModelPreset.rapidActingAdult
        let older = minutesAgo(180)
        let younger = minutesAgo(100)
        // The leak is taken to have started long after both doses were delivered
        let leak = minutesAgo(60)
        let host = FakeLostInsulinHost(LostInsulinCycleState(
            deliveries: [bolus(5, minutesAgo: 180), bolus(1.5, minutesAgo: 100)],
            insulinModel: model, activeInsulin: 10, maxBolus: 10
        ))
        let manager = lostInsulinManager(host, store: try emptyStore())
        let booked = await manager.book(units: units(2.15), at: leak, isAutomatic: true)
        let entry = try XCTUnwrap(booked)
        XCTAssertEqual(entry.date, leak)

        func dose(_ volume: Double, at date: Date) -> LoopAlgorithm.BasalRelativeDose {
            LoopAlgorithm.BasalRelativeDose(type: .bolus, startDate: date, endDate: date, volume: volume, insulinModel: model)
        }
        let delivered = [dose(5, at: older), dose(1.5, at: younger)]

        // The negative boluses the booking produces sit at the deliveries, not at the leak, the same share of each
        let volumes = entry.doseEntries.map(\.volume)
        XCTAssertEqual(entry.doseEntries.map(\.startDate), [younger, older])
        XCTAssertEqual(volumes.reduce(0, +), -2.15, accuracy: 1e-9)
        XCTAssertEqual(volumes[0] / 1.5, volumes[1] / 5, accuracy: 1e-9)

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

    /// Booking raises the headroom under the maximum active insulin by what the lost insulin was holding of it, and
    /// never beyond the maximum (issue #3).
    func testBookingGivesBackOnlyTheHeadroomTheLostInsulinHeld() {
        let maxActiveInsulin = 6.0
        let deliveredAt = minutesAgo(90)
        func bolus(_ volume: Double) -> LoopAlgorithm.BasalRelativeDose {
            LoopAlgorithm.BasalRelativeDose(type: .bolus, startDate: deliveredAt, endDate: deliveredAt, volume: volume)
        }
        func headroom(_ doses: [LoopAlgorithm.BasalRelativeDose]) -> Double {
            max(0, maxActiveInsulin - doses.insulinOnBoard(at: now))
        }
        let before = headroom([bolus(5)])
        XCTAssertEqual(headroom([bolus(5), bolus(-2)]) - before, [bolus(2)].insulinOnBoard(at: now), accuracy: 1e-9)
        // Even with the whole dose booked as lost
        XCTAssertEqual(headroom([bolus(5), bolus(-5)]), maxActiveInsulin, accuracy: 1e-9)
    }

    // MARK: - With the monitor

    private func monitorInput(
        counteraction rate: Double,
        discrepancy: Double,
        carbsOnBoard: Double = 0,
        insulinOnBoard: Double = 2,
        glucose values: [Double] = Array(repeating: 150.0, count: 8) + [155, 160, 165]
    ) -> InsulinEffectMonitorInput {
        let readings = values.enumerated().map { index, value in
            InsulinEffectMonitorInput.Reading(date: now.addingTimeInterval(-Double(values.count - 1 - index) * 300), glucose: LoopQuantity(unit: .milligramsPerDeciliter, doubleValue: value), trendRate: nil)
        }
        return InsulinEffectMonitorInput(
            now: now,
            readings: readings,
            counteraction: rates(Array(repeating: rate, count: 13)),
            discrepancies: [InsulinEffectMonitorInput.Change(end: now, change: LoopQuantity(unit: .milligramsPerDeciliter, doubleValue: discrepancy))],
            insulinOnBoard: units(insulinOnBoard),
            carbsOnBoard: LoopQuantity(unit: .gram, doubleValue: carbsOnBoard),
            insulinSensitivity: LoopQuantity(unit: .milligramsPerDeciliterPerInternationalUnit, doubleValue: 40),
            carbRatio: LoopQuantity(unit: .gramsPerUnit, doubleValue: 10)
        )
    }

    private func assess(_ input: InsulinEffectMonitorInput) -> InsulinEffectAssessment {
        InsulinEffectMonitor.assess(input, settings: InsulinEffectMonitorSettings())
    }

    /// The estimate under `assessment`, from the same 13 five-minute rates as `monitorInput`, no carbs, and a 10 U
    /// bolus two hours ago that has shown half its effect.
    private func estimate(counteraction rate: Double, under assessment: InsulinEffectAssessment) -> LostInsulinEstimate? {
        LostInsulinEstimator.estimate(
            from: LostInsulinEstimator.Input(
                now: now,
                latestReading: now,
                counteraction: rates(Array(repeating: rate, count: 13)),
                carbEffects: rates(Array(repeating: 0, count: 13)),
                insulinSensitivity: LoopQuantity(unit: .milligramsPerDeciliterPerInternationalUnit, doubleValue: 40),
                insulinModel: FixedInsulinModel(remaining: 0.5),
                deliveries: [bolus(10, minutesAgo: 120)],
                maxBolus: units(10)
            ),
            assessment: assessment
        )
    }

    func testEstimatesLostInsulinAtAttention() throws {
        let assessment = assess(monitorInput(counteraction: 3, discrepancy: 40))
        XCTAssertEqual(assessment.level, .attention)
        let lost = try XCTUnwrap(estimate(counteraction: 3, under: assessment))
        // 3 mg/dL/min for 65 min, nothing explained by carbs: 195 mg/dL, 4.875 U missing effect; at half the
        // effect shown that needs 9.75 U of the 10 U delivered, capped at the 2 U still active
        XCTAssertEqual(try XCTUnwrap(unitsValue(lost.units)), 2, accuracy: 1e-9)
        XCTAssertEqual(lost.portions.map(\.date), [minutesAgo(120)])
    }

    func testEstimatesLostInsulinWhileOnlyWatching() {
        let assessment = assess(monitorInput(counteraction: 3, discrepancy: 0))
        XCTAssertEqual(assessment.level, .watch)
        XCTAssertNotNil(estimate(counteraction: 3, under: assessment))
    }

    func testDoesNotEstimateWhenAllIsAsExpected() {
        let assessment = assess(monitorInput(counteraction: 0, discrepancy: 0))
        XCTAssertEqual(assessment.level, .normal)
        // Not even from a rise that would give one
        XCTAssertNil(estimate(counteraction: 3, under: assessment))
    }

    func testDoesNotEstimateWithCarbsOnBoard() {
        let assessment = assess(monitorInput(counteraction: 3, discrepancy: 40, carbsOnBoard: 5.1))
        XCTAssertTrue(assessment.level.isWarning)
        XCTAssertNil(estimate(counteraction: 3, under: assessment))
    }

    func testNoEstimateWhileTheLevelIsHeldBack() {
        let assessment = assess(monitorInput(counteraction: 3, discrepancy: 40))
        var assessments = InsulinEffectAssessments()

        // First evaluation of the rise: nothing held the level yet, so the screen still reads normal
        assessments.update(asDelivered: assessment, corrected: assessment) { estimate(counteraction: 3, under: $0) }
        XCTAssertEqual(assessments.shown.level, .normal)
        XCTAssertNil(assessments.estimate)

        // Second evaluation, with the first one's signal behind it
        assessments.update(asDelivered: assessment, corrected: assessment) { estimate(counteraction: 3, under: $0) }
        XCTAssertEqual(assessments.shown.level, .attention)
        XCTAssertNotNil(assessments.estimate)
    }

    // MARK: - What is shown while lost insulin is booked

    /// A pod that keeps leaking must keep warning after a booking, although the corrected doses explain the rise.
    func testBookingDoesNotQuietenTheMonitor() {
        let asDelivered = assess(monitorInput(counteraction: 3, discrepancy: 40))
        let corrected = assess(monitorInput(counteraction: 0, discrepancy: 0))
        var assessments = InsulinEffectAssessments()
        // Before the booking both are the same
        for _ in 1...2 {
            assessments.update(asDelivered: asDelivered, corrected: asDelivered) { estimate(counteraction: 3, under: $0) }
        }
        XCTAssertEqual(assessments.shown.level, .attention)
        XCTAssertEqual(assessments.shown, assessments.corrected)
        XCTAssertNotNil(assessments.estimate)

        assessments.update(asDelivered: asDelivered, corrected: corrected) { estimate(counteraction: 3, under: $0) }
        XCTAssertEqual(assessments.shown.level, .attention)
        XCTAssertEqual(assessments.shown.signals, asDelivered.signals)
        // The loss is booked already, so it is not offered, notified about or booked again
        XCTAssertEqual(assessments.corrected.level, .normal)
        XCTAssertNil(assessments.estimate)
    }

    /// The estimate goes by the reading that has booked lost insulin deducted.
    func testTheEstimateIsMadeFromTheCorrectedReading() throws {
        let asDelivered = assess(monitorInput(counteraction: 3, discrepancy: 40))
        let corrected = assess(monitorInput(counteraction: 3, discrepancy: 40, insulinOnBoard: 1.2))
        var assessments = InsulinEffectAssessments()
        for _ in 1...2 {
            assessments.update(asDelivered: asDelivered, corrected: corrected) { estimate(counteraction: 3, under: $0) }
        }
        // Held to the 1.2 U still active after the booking, not to the 2 U on the pump's records
        XCTAssertEqual(try XCTUnwrap(unitsValue(assessments.estimate?.units)), 1.2, accuracy: 1e-9)
    }

    /// Right after a booking the old estimate must be gone, or the same loss could be booked twice before the next
    /// loop cycle.
    func testTheEstimateIsDroppedAfterABookingButTheLevelStays() {
        let assessment = assess(monitorInput(counteraction: 3, discrepancy: 40))
        var assessments = InsulinEffectAssessments()
        for _ in 1...2 {
            assessments.update(asDelivered: assessment, corrected: assessment) { estimate(counteraction: 3, under: $0) }
        }
        XCTAssertNotNil(assessments.estimate)
        assessments.dropEstimate()
        XCTAssertNil(assessments.estimate)
        XCTAssertEqual(assessments.shown.level, .attention)
    }

    // MARK: - Automatic booking

    private var automaticSettings: LostInsulinSettings {
        var settings = LostInsulinSettings()
        settings.automaticBookingEnabled = true
        return settings
    }

    /// By default at "Attention", with glucose unchanged in an hour in which insulin should have lowered it by 60 mg/dL.
    private func assessment(
        level: InsulinEffectLevel = .attention,
        glucose: Double = 200,
        hourChange: Double? = 0,
        expectedDrop: Double = 60,
        carbsOnBoard: Double = 0
    ) -> InsulinEffectAssessment {
        func mgdl(_ value: Double) -> LoopQuantity {
            LoopQuantity(unit: .milligramsPerDeciliter, doubleValue: value)
        }
        var assessment = InsulinEffectAssessment(level: level, signalLevel: level, date: now)
        assessment.glucose = mgdl(glucose)
        assessment.hourChange = hourChange.map(mgdl)
        assessment.expectedHourDrop = mgdl(expectedDrop)
        assessment.carbsOnBoard = LoopQuantity(unit: .gram, doubleValue: carbsOnBoard)
        return assessment
    }

    private func lost(_ value: Double = 2) -> LostInsulinEstimate {
        LostInsulinEstimate(date: minutesAgo(60), portions: [LostInsulinEntry.Portion(date: minutesAgo(80), units: value)])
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

    private func autoUnits(
        _ assessment: InsulinEffectAssessment,
        estimate: LostInsulinEstimate? = nil,
        settings: LostInsulinSettings? = nil,
        booked: [LostInsulinEntry] = [],
        deleted: [DeletedLostInsulinBooking] = []
    ) -> Double? {
        unitsValue(LostInsulinAutoBooking.units(of: estimate ?? lost(), assessment: assessment, settings: settings ?? automaticSettings,
                                                booked: booked, deleted: deleted, now: now))
    }

    /// The 2 U estimate comes out as the 1.5 U a single booking may take.
    func testAutomaticBookingIsOffByDefault() {
        XCTAssertFalse(LostInsulinSettings().automaticBookingEnabled)
        XCTAssertNil(autoUnits(assessment(), settings: LostInsulinSettings()))
        XCTAssertEqual(autoUnits(assessment()), 1.5)
    }

    /// The other signs also fit an under-bolused meal, where the insulin on board is real.
    func testAutomaticBookingNeedsACorrectionThatIsNotWorking() {
        // Down by a third of the 60 mg/dL expected, and by more than that
        XCTAssertEqual(autoUnits(assessment(hourChange: -20)), 1.5)
        XCTAssertNil(autoUnits(assessment(hourChange: -21)))
        // Too little insulin at work to tell
        XCTAssertEqual(autoUnits(assessment(expectedDrop: 30)), 1.5)
        XCTAssertNil(autoUnits(assessment(expectedDrop: 29)))
        // No reading an hour ago
        XCTAssertNil(autoUnits(assessment(hourChange: nil)))
        // A meal under way
        XCTAssertNil(autoUnits(assessment(carbsOnBoard: 5.1)))
    }

    /// From 180 mg/dL on, the automatic booking and the monitor must agree on what a correction that is not working
    /// is; below that the monitor never raises its signal.
    func testACorrectionNotWorkingIsTheMonitorsSignalWithoutItsGlucoseLimit() {
        func evaluated(_ glucose: Double, counteraction: Double) -> InsulinEffectAssessment {
            assess(monitorInput(counteraction: counteraction, discrepancy: 0, glucose: Array(repeating: glucose, count: 13)))
        }
        // Flat for an hour while insulin should have lowered glucose by 60 mg/dL
        let high = evaluated(200, counteraction: 1)
        XCTAssertTrue(high.signals.contains(.correctionNotWorking))
        XCTAssertTrue(LostInsulinAutoBooking.isCorrectionNotWorking(high))
        // By 24 mg/dL: too little to tell
        let littleInsulin = evaluated(200, counteraction: 0.4)
        XCTAssertFalse(littleInsulin.signals.contains(.correctionNotWorking))
        XCTAssertFalse(LostInsulinAutoBooking.isCorrectionNotWorking(littleInsulin))

        let lower = evaluated(150, counteraction: 1)
        XCTAssertFalse(lower.signals.contains(.correctionNotWorking))
        XCTAssertTrue(LostInsulinAutoBooking.isCorrectionNotWorking(lower))
    }

    /// Not at "Watch": the level shows only once it has held for two evaluations.
    func testAutomaticBookingNeedsTheAttentionLevel() {
        XCTAssertNil(autoUnits(assessment(level: .watch)))
        XCTAssertEqual(autoUnits(assessment(level: .attention)), 1.5)
    }

    func testAutomaticBookingNeedsTheGlucoseThreshold() {
        XCTAssertEqual(autoUnits(assessment(glucose: 140)), 1.5)
        XCTAssertNil(autoUnits(assessment(glucose: 139)))
        var settings = automaticSettings
        settings.automaticBookingMinimumGlucose = LoopQuantity(unit: .milligramsPerDeciliter, doubleValue: 180)
        XCTAssertNil(autoUnits(assessment(glucose: 179), settings: settings))
    }

    func testAutomaticBookingIsCappedPerBooking() {
        XCTAssertEqual(autoUnits(assessment(), estimate: lost(4)), 1.5)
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

    /// Deleting an automatic booking says it was a false alarm, so it must not free the limits for the next one.
    func testDeletedAutomaticBookingsCountAgainstTheLimits() {
        func deleted(_ units: Double, bookedMinutesAgo booked: Double, deletedMinutesAgo deleted: Double) -> DeletedLostInsulinBooking {
            DeletedLostInsulinBooking(units: units, bookedDate: minutesAgo(booked), deletedDate: minutesAgo(deleted))
        }
        // The minimum interval starts at the deletion
        XCTAssertNil(autoUnits(assessment(), deleted: [deleted(0.5, bookedMinutesAgo: 60, deletedMinutesAgo: 29)]))
        XCTAssertEqual(autoUnits(assessment(), deleted: [deleted(0.5, bookedMinutesAgo: 60, deletedMinutesAgo: 31)]), 1.5)
        // The amount counts within the period, together with what is still booked
        XCTAssertNil(autoUnits(assessment(), booked: [entry(1.5, bookedMinutesAgo: 60)],
                               deleted: [deleted(1.5, bookedMinutesAgo: 100, deletedMinutesAgo: 40)]))
        // Booked before the period
        XCTAssertEqual(autoUnits(assessment(), deleted: [deleted(3, bookedMinutesAgo: 181, deletedMinutesAgo: 40)]), 1.5)
    }

    // MARK: - Booking

    /// A leak loses the same share of everything that runs through it, so a booking takes that share of every
    /// candidate, at the candidate's own delivery time.
    @MainActor
    func testBookingTakesTheSameShareOfEveryCandidate() async throws {
        let host = FakeLostInsulinHost(cycleState())
        let store = try emptyStore()
        let manager = lostInsulinManager(host, store: store)
        let booked = await manager.book(units: units(1.3), at: minutesAgo(60), isAutomatic: false)
        let entry = try XCTUnwrap(booked)
        // 1.3 of the 6.5 U delivered is a fifth of each dose
        XCTAssertEqual(entry.date, minutesAgo(60))
        XCTAssertEqual(entry.portions.map(\.date), [minutesAgo(100), minutesAgo(180)])
        XCTAssertEqual(entry.portions[0].units, 0.3, accuracy: 1e-9)
        XCTAssertEqual(entry.portions[1].units, 1, accuracy: 1e-9)
        XCTAssertFalse(entry.isAutomatic)
        XCTAssertEqual(entry.insulinType, .novolog)
        XCTAssertEqual(entry.bookedDate, now)
        XCTAssertEqual(store.entries, [entry])
        XCTAssertEqual(host.changes, 1)
    }

    @MainActor
    func testBookingIsHeldToTheMaximum() async throws {
        // What the candidates delivered
        let deliveredHost = FakeLostInsulinHost(cycleState())
        let delivered = lostInsulinManager(deliveredHost, store: try emptyStore())
        XCTAssertEqual(try XCTUnwrap(unitsValue(delivered.maximum(at: minutesAgo(60)))), 6.5, accuracy: 1e-9)
        let bookedEverything = await delivered.book(units: units(99), at: minutesAgo(60), isAutomatic: false)
        let everything = try XCTUnwrap(bookedEverything)
        XCTAssertEqual(everything.portions.count, 2)
        XCTAssertEqual(everything.portions[0].units, 1.5, accuracy: 1e-9)
        XCTAssertEqual(everything.portions[1].units, 5, accuracy: 1e-9)

        // The insulin still active
        let activeHost = FakeLostInsulinHost(cycleState(activeInsulin: 1))
        let active = lostInsulinManager(activeHost, store: try emptyStore("\(#function)-active"))
        XCTAssertEqual(try XCTUnwrap(unitsValue(active.maximum(at: minutesAgo(60)))), 1, accuracy: 1e-9)
        let bookedCapped = await active.book(units: units(3), at: minutesAgo(60), isAutomatic: false)
        let capped = try XCTUnwrap(bookedCapped)
        XCTAssertEqual(try XCTUnwrap(unitsValue(capped.units)), 1, accuracy: 1e-9)

        // The maximum bolus
        let maxBolusHost = FakeLostInsulinHost(cycleState(maxBolus: 2))
        let maxBolus = lostInsulinManager(maxBolusHost, store: try emptyStore("\(#function)-maxBolus"))
        XCTAssertEqual(try XCTUnwrap(unitsValue(maxBolus.maximum(at: minutesAgo(60)))), 2, accuracy: 1e-9)
    }

    func testMaximumIsRoundedDownAndNeverNegative() {
        XCTAssertEqual(LostInsulinEstimator.maximum(delivered: 6.5, activeInsulin: 1.234, maxBolus: 10), 1.2, accuracy: 1e-9)
        XCTAssertEqual(LostInsulinEstimator.maximum(delivered: 6.5, activeInsulin: -1, maxBolus: 10), 0)
    }

    @MainActor
    func testNothingIsBookedBeforeTheFirstLoopCycle() async throws {
        let host = FakeLostInsulinHost(nil)
        let store = try emptyStore()
        let manager = lostInsulinManager(host, store: store)
        XCTAssertNil(manager.maximum(at: minutesAgo(60)))
        XCTAssertEqual(manager.candidates(lostFrom: minutesAgo(60)), [])
        let booked = await manager.book(units: units(1), at: minutesAgo(60), isAutomatic: false)
        XCTAssertNil(booked)
        XCTAssertEqual(store.entries, [])
        XCTAssertEqual(host.changes, 0)
    }

    /// The estimate and the booking compute the candidates separately; booking an estimate as it stands must take
    /// the insulin off exactly where the estimate said.
    @MainActor
    func testABookedEstimateIsTakenOffWhereTheEstimateSaid() async throws {
        let state = cycleState()
        // 1 mg/dL/min beyond the carbs for 60 min at 40 mg/dL/U is 1.5 U of missing effect; the 6.5 U delivered
        // would have shown 2.6 U, so the share is 0.577 and 3.75 U were lost
        let estimated = try XCTUnwrap(estimate(counteraction: Array(repeating: 2, count: 12), deliveries: state.deliveries))
        XCTAssertEqual(try XCTUnwrap(unitsValue(estimated.units)), 3.75, accuracy: 1e-9)

        let host = FakeLostInsulinHost(state)
        let manager = lostInsulinManager(host, store: try emptyStore())
        let booked = await manager.book(units: estimated.units, at: estimated.date, isAutomatic: true)
        let entry = try XCTUnwrap(booked)
        XCTAssertEqual(entry.date, estimated.date)
        XCTAssertEqual(entry.portions.map(\.date), estimated.portions.map(\.date))
        for (bookedPortion, estimatedPortion) in zip(entry.portions, estimated.portions) {
            XCTAssertEqual(bookedPortion.units, estimatedPortion.units, accuracy: 1e-9)
        }
    }

    @MainActor
    func testDeletingAnEntry() async throws {
        let host = FakeLostInsulinHost(cycleState())
        let store = try emptyStore()
        let manager = lostInsulinManager(host, store: store)
        let booked = await manager.book(units: units(1), at: minutesAgo(60), isAutomatic: false)
        let entry = try XCTUnwrap(booked)
        await manager.delete(entry)
        XCTAssertEqual(store.entries, [])
        XCTAssertEqual(host.changes, 2)
    }

    // MARK: - Insulin entered by hand

    /// A pen or inhaled dose never ran through the cannula, so a leak cannot have swallowed it. Lost insulin is
    /// entered by hand too, and must stay, or loss already booked would be booked again.
    func testInsulinEnteredByHandIsNoCandidate() {
        let model = FixedInsulinModel(remaining: 0.6)
        func dose(_ volume: Double, minutesAgo minutes: Double, byHand: Bool) -> SimpleInsulinDose {
            SimpleInsulinDose(deliveryType: .bolus, automatic: false, startDate: minutesAgo(minutes), endDate: minutesAgo(minutes),
                              volume: volume, insulinModel: model, manuallyEntered: byHand)
        }
        let doses = [
            dose(2, minutesAgo: 120, byHand: false),
            // a pen
            dose(3, minutesAgo: 90, byHand: true),
            // lost insulin already booked from the pump's bolus
            dose(-0.5, minutesAgo: 120, byHand: true)
        ]
        let deliveries = LostInsulinDelivery.throughThePump(doses)
        XCTAssertEqual(deliveries.map(\.start), [minutesAgo(120), minutesAgo(120)])
        XCTAssertEqual(deliveries.map { unitsValue($0.units) }, [2, -0.5])
        // Only what is left of the pump's bolus can still be lost
        XCTAssertEqual(candidates(lostFrom: 60, deliveries: deliveries).map(\.units), [1.5])
        // The mark survives trimming the dose to a window
        XCTAssertTrue(dose(3, minutesAgo: 90, byHand: true).trimmed(to: now).manuallyEntered)
    }

    // MARK: - After each loop cycle

    /// A manager with its own store and notification time, and a recorder for its notifications.
    @MainActor
    private func handlingManager(_ host: FakeLostInsulinHost, notifier: RecordingNotifier, name: String = #function) throws -> LostInsulinManager {
        let suite = "\(name)-defaults"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defaults.removePersistentDomain(forName: suite)
        let now = self.now
        return LostInsulinManager(store: try emptyStore(name), host: host, now: { now }, defaults: defaults, notifier: notifier)
    }

    @MainActor
    func testAutomaticBookingBooksAndReportsIt() async throws {
        let host = FakeLostInsulinHost(cycleState())
        let notifier = RecordingNotifier()
        let manager = try handlingManager(host, notifier: notifier)
        let booking = manager.handle(lost(), assessment: assessment(), settings: automaticSettings)
        XCTAssertNotNil(booking)
        await booking?.value
        // The 2 U estimate, held to the 1.5 U a single automatic booking may take
        XCTAssertEqual(host.changes, 1)
        XCTAssertEqual(notifier.reported.count, 1)
        XCTAssertEqual(notifier.reported.first ?? 0, 1.5, accuracy: 1e-9)
        XCTAssertEqual(notifier.suggested, [])
    }

    /// Issue #4 item 12: when automatic booking is on but does not book, the user is told instead of nothing.
    @MainActor
    func testAnAutomaticBookingThatBooksNothingSuggestsBookingInstead() async throws {
        // No loop cycle to book from, so the booking itself finds nothing
        let host = FakeLostInsulinHost(nil)
        let notifier = RecordingNotifier()
        let manager = try handlingManager(host, notifier: notifier)
        await manager.handle(lost(), assessment: assessment(), settings: automaticSettings)?.value
        XCTAssertEqual(host.changes, 0)
        XCTAssertEqual(notifier.reported, [])
        XCTAssertEqual(notifier.suggested, [2])
    }

    @MainActor
    func testAnAutomaticBookingBlockedByALimitSuggestsBookingInstead() throws {
        let host = FakeLostInsulinHost(cycleState())
        let notifier = RecordingNotifier()
        let manager = try handlingManager(host, notifier: notifier)
        // Below the glucose threshold of the automatic booking
        XCTAssertNil(manager.handle(lost(), assessment: assessment(glucose: 130), settings: automaticSettings))
        XCTAssertEqual(notifier.suggested, [2])
    }

    /// No estimate, or the monitor off, which gives none
    @MainActor
    func testNothingHappensWithoutAnEstimate() throws {
        let host = FakeLostInsulinHost(cycleState())
        let notifier = RecordingNotifier()
        let manager = try handlingManager(host, notifier: notifier)
        XCTAssertNil(manager.handle(nil, assessment: assessment(), settings: automaticSettings))
        XCTAssertEqual(host.changes, 0)
        XCTAssertEqual(notifier.suggested, [])
    }

    @MainActor
    func testSuggestionsAreSpacedOut() throws {
        let notifier = RecordingNotifier()
        let host = FakeLostInsulinHost(cycleState())
        let manager = try handlingManager(host, notifier: notifier)
        manager.handle(lost(), assessment: assessment(), settings: LostInsulinSettings())
        manager.handle(lost(), assessment: assessment(), settings: LostInsulinSettings())
        XCTAssertEqual(notifier.suggested, [2])
    }

    @MainActor
    func testNoSuggestionWhenSwitchedOffOrBelowTheLevel() throws {
        let host = FakeLostInsulinHost(cycleState())

        var off = LostInsulinSettings()
        off.notificationsEnabled = false
        let offNotifier = RecordingNotifier()
        try handlingManager(host, notifier: offNotifier, name: "\(#function)-off").handle(lost(), assessment: assessment(), settings: off)
        XCTAssertEqual(offNotifier.suggested, [])

        var attentionOnly = LostInsulinSettings()
        attentionOnly.notificationLevel = .attention
        let levelNotifier = RecordingNotifier()
        try handlingManager(host, notifier: levelNotifier, name: "\(#function)-level").handle(lost(), assessment: assessment(level: .watch), settings: attentionOnly)
        XCTAssertEqual(levelNotifier.suggested, [])
    }

    // MARK: - Half hours

    /// The screens list an entry per half hour on the clock: dozens of basal slices would be unreadable.
    func testPortionsAreSummedPerHalfHourOnTheClock() throws {
        // `now` is midnight UTC
        let portions = [
            LostInsulinEntry.Portion(date: minutesAgo(5), units: 0.2),
            LostInsulinEntry.Portion(date: minutesAgo(30), units: 0.3),
            LostInsulinEntry.Portion(date: minutesAgo(31), units: 0.5),
            LostInsulinEntry.Portion(date: minutesAgo(65), units: 0.1)
        ]
        let utc = try XCTUnwrap(TimeZone(identifier: "UTC"))
        let halfHours = LostInsulinEntry.halfHours(of: portions, timeZone: utc)
        // Youngest first; a portion right on the half hour opens it
        XCTAssertEqual(halfHours.map(\.interval.start), [minutesAgo(30), minutesAgo(60), minutesAgo(90)])
        XCTAssertTrue(halfHours.allSatisfy { $0.interval.duration == .minutes(30) })
        let sums = halfHours.compactMap { unitsValue($0.units) }
        XCTAssertEqual(sums.count, 3)
        XCTAssertEqual(sums[0], 0.5, accuracy: 1e-9)
        XCTAssertEqual(sums[1], 0.5, accuracy: 1e-9)
        XCTAssertEqual(sums[2], 0.1, accuracy: 1e-9)

        // On the local clock: India is 5:30 ahead, so its half hours fall on the same instants; Nepal is 5:45 ahead,
        // so midnight UTC is 5:45 there and the youngest half hour began at 5:30, a quarter of an hour earlier
        let india = try XCTUnwrap(TimeZone(identifier: "Asia/Kolkata"))
        XCTAssertEqual(LostInsulinEntry.halfHours(of: portions, timeZone: india), halfHours)
        let nepal = try XCTUnwrap(TimeZone(identifier: "Asia/Kathmandu"))
        XCTAssertEqual(LostInsulinEntry.halfHours(of: portions, timeZone: nepal).first?.interval.start, minutesAgo(15))
    }

    // MARK: - Chart

    private func leak(minutesAgo minutes: Double, _ portionUnits: [Double]) -> LostInsulinEntry {
        LostInsulinEntry(
            id: UUID(),
            date: minutesAgo(minutes),
            // Delivered before the leak began, five minutes apart
            portions: portionUnits.enumerated().map { index, units in
                LostInsulinEntry.Portion(date: minutesAgo(minutes + Double(index + 1) * 5), units: units)
            },
            insulinType: .novolog,
            isAutomatic: false,
            bookedDate: now
        )
    }

    func testChartShowsOnePointPerLeakWithTheWholeAmount() throws {
        let doses = LostInsulinEntry.chartDoses(of: [leak(minutesAgo: 70, [0.5, 0.3, 0.4])], from: minutesAgo(360))

        XCTAssertEqual(doses.count, 1)
        let dose = try XCTUnwrap(doses.first)
        XCTAssertTrue(dose.isLostInsulin)
        XCTAssertEqual(dose.startDate, minutesAgo(70))
        XCTAssertEqual(dose.volume, -1.2, accuracy: 1e-9)
        // The height in the chart
        XCTAssertEqual(dose.netBasalUnits, -1.2, accuracy: 1e-9)
    }

    func testChartAddsUpLeaksOfTheSameHalfHour() throws {
        let utc = try XCTUnwrap(TimeZone(identifier: "UTC"))
        // `now` is midnight UTC: 22:35 and 22:50 share a half hour, 23:00 opens the next one
        let entries = [leak(minutesAgo: 60, [0.2]), leak(minutesAgo: 70, [0.5]), leak(minutesAgo: 85, [0.3, 0.4])]
        let doses = LostInsulinEntry.chartDoses(of: entries, from: minutesAgo(360), timeZone: utc)

        // Oldest first, at the earliest leak of the half hour
        XCTAssertEqual(doses.map(\.startDate), [minutesAgo(85), minutesAgo(60)])
        XCTAssertEqual(doses[0].volume, -1.2, accuracy: 1e-9)
        XCTAssertEqual(doses[1].volume, -0.2, accuracy: 1e-9)
    }

    func testChartLeavesOutLeaksBeforeItsStart() {
        let entries = [leak(minutesAgo: 200, [1]), leak(minutesAgo: 60, [0.5])]
        XCTAssertEqual(LostInsulinEntry.chartDoses(of: entries, from: minutesAgo(120)).map(\.startDate), [minutesAgo(60)])
        XCTAssertTrue(LostInsulinEntry.chartDoses(of: [], from: minutesAgo(120)).isEmpty)
    }

    // MARK: - Amounts

    func testAmountsHaveAtMostTwoDecimals() {
        let german = LostInsulinEntry.amountFormatter(locale: Locale(identifier: "de_AT"))
        // A sum of portions can miss the step by a rounding error; rounded down with three decimals this was 1,149
        XCTAssertEqual(german.string(from: NSNumber(value: 1.15 - 1e-12)), "1,15")
        XCTAssertEqual(german.string(from: NSNumber(value: 1.15 + 1e-12)), "1,15")
        XCTAssertEqual(german.string(from: NSNumber(value: 1.2)), "1,2")
        XCTAssertEqual(german.string(from: NSNumber(value: 3)), "3")
    }

    func testTypedAmountIsCutOffAfterTwoDecimals() {
        XCTAssertEqual(LostInsulinEntry.limitingDecimals(of: "1,149", decimalSeparator: ","), "1,14")
        XCTAssertEqual(LostInsulinEntry.limitingDecimals(of: "1,1", decimalSeparator: ","), "1,1")
        XCTAssertEqual(LostInsulinEntry.limitingDecimals(of: "1,", decimalSeparator: ","), "1,")
        XCTAssertEqual(LostInsulinEntry.limitingDecimals(of: "12", decimalSeparator: ","), "12")
        XCTAssertEqual(LostInsulinEntry.limitingDecimals(of: "", decimalSeparator: ","), "")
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

        store.delete(id: recent.id, now: now)
        XCTAssertEqual(LostInsulinStore(defaults: defaults).entries, [])
    }

    func testStoreRemembersDeletedAutomaticBookings() throws {
        let defaults = try XCTUnwrap(UserDefaults(suiteName: #function))
        defaults.removePersistentDomain(forName: #function)
        let store = LostInsulinStore(defaults: defaults)
        let automatic = entry(0.5, bookedMinutesAgo: 20)
        let manual = entry(0.7, bookedMinutesAgo: 10, isAutomatic: false)
        store.add(automatic, now: now)
        store.add(manual, now: now)
        store.delete(id: automatic.id, now: now)
        store.delete(id: manual.id, now: now)
        XCTAssertEqual(store.entries, [])

        // Only the automatic one, also after a restart
        let expected = [DeletedLostInsulinBooking(units: 0.5, bookedDate: minutesAgo(20), deletedDate: now)]
        XCTAssertEqual(store.deletedBookings, expected)
        XCTAssertEqual(LostInsulinStore(defaults: defaults).deletedBookings, expected)

        // Dropped once it is too old to matter
        let later = now.addingTimeInterval(LostInsulinStore.deletedBookingRetention + 60)
        let next = entry(0.3, bookedMinutesAgo: 0)
        store.add(next, now: later)
        store.delete(id: next.id, now: later)
        XCTAssertEqual(store.deletedBookings.map(\.units), [0.3])
    }

    func testDefaultSettings() throws {
        let settings = LostInsulinSettings()
        XCTAssertTrue(settings.notificationsEnabled)
        XCTAssertEqual(settings.notificationLevel, .watch)
        XCTAssertFalse(settings.automaticBookingEnabled)
        XCTAssertTrue(settings.automaticBookingNotificationsEnabled)
        XCTAssertEqual(unitsValue(settings.automaticBookingMaximumPerBooking), 1.5)
        XCTAssertEqual(unitsValue(settings.automaticBookingMaximumPerPeriod), 3)
        XCTAssertEqual(settings.automaticBookingPeriod.doubleValue(for: .minute), 180)
        XCTAssertEqual(settings.automaticBookingMinimumInterval.doubleValue(for: .minute), 30)
        XCTAssertEqual(settings.automaticBookingMinimumGlucose.doubleValue(for: .milligramsPerDeciliter), 140)
        // Missing keys fall back to them
        XCTAssertEqual(try JSONDecoder().decode(LostInsulinSettings.self, from: Data("{}".utf8)), settings)
    }

    func testSettingsRoundTrip() throws {
        var settings = LostInsulinSettings()
        settings.automaticBookingEnabled = true
        settings.notificationsEnabled = false
        settings.notificationLevel = .attention
        settings.automaticBookingMaximumPerBooking = units(1)
        settings.automaticBookingPeriod = LoopQuantity(unit: .minute, doubleValue: 240)
        settings.automaticBookingMinimumGlucose = LoopQuantity(unit: .milligramsPerDeciliter, doubleValue: 200)
        let decoded = try JSONDecoder().decode(LostInsulinSettings.self, from: JSONEncoder().encode(settings))
        XCTAssertEqual(decoded, settings)
    }

    /// Earlier versions stored them among the monitor's settings, under the same keys.
    func testSettingsAreTakenOverFromTheMonitorsSettings() throws {
        let defaults = try XCTUnwrap(UserDefaults(suiteName: #function))
        defaults.removePersistentDomain(forName: #function)
        XCTAssertEqual(defaults.lostInsulinSettings, LostInsulinSettings())

        let key = "com.loopkit.Loop.insulinEffectMonitorSettings"
        let stored = #"{"isEnabled":true,"riseRateThreshold":2,"lostInsulinNotificationLevel":3,"automaticBookingEnabled":true,"automaticBookingMaximumPerBooking":1,"automaticBookingPeriodMinutes":240,"automaticBookingMinimumGlucose":180}"#
        defaults.set(Data(stored.utf8), forKey: key)
        var expected = LostInsulinSettings()
        expected.notificationLevel = .attention
        expected.automaticBookingEnabled = true
        expected.automaticBookingMaximumPerBooking = units(1)
        expected.automaticBookingPeriod = LoopQuantity(unit: .minute, doubleValue: 240)
        // 180 mg/dL was the default and gives way to the new one
        XCTAssertEqual(defaults.lostInsulinSettings, expected)

        // They outlast a change to the monitor's settings, which no longer hold them
        defaults.insulinEffectMonitorSettings = InsulinEffectMonitorSettings()
        XCTAssertEqual(defaults.lostInsulinSettings, expected)
    }

    func testAChosenBookingGlucoseIsTakenOver() throws {
        let chosen = try XCTUnwrap(LostInsulinSettings(monitorSettingsData: Data(#"{"automaticBookingMinimumGlucose":200}"#.utf8)))
        XCTAssertEqual(chosen.automaticBookingMinimumGlucose.doubleValue(for: .milligramsPerDeciliter), 200)
        XCTAssertNil(LostInsulinSettings(monitorSettingsData: Data("unreadable".utf8)))
    }
}
