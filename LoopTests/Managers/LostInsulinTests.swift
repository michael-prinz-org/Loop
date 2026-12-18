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

/// Records the times the share shown is asked for, to pin down what the estimate measures from.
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

    /// Five-minute counteraction rates ending now, oldest first.
    private func counteraction(_ rates: [Double]) -> [InsulinEffectMonitorInput.Rate] {
        rates.enumerated().map { index, rate in
            let end = now.addingTimeInterval(-Double(rates.count - 1 - index) * 300)
            return InsulinEffectMonitorInput.Rate(start: end.addingTimeInterval(-300), end: end, rate: perMinute(rate))
        }
    }

    private func bolus(_ value: Double, minutesAgo minutes: Double) -> InsulinEffectMonitorInput.Delivery {
        let date = minutesAgo(minutes)
        return InsulinEffectMonitorInput.Delivery(start: date, end: date, units: units(value))
    }

    private func estimate(
        rates: [Double],
        allowance: Double = 1,
        remaining: Double = 0.6,
        deliveries: [InsulinEffectMonitorInput.Delivery]? = nil,
        activeInsulin: Double = 10,
        maxBolus: Double = 10
    ) -> LostInsulinEstimate? {
        LostInsulinEstimator.estimate(
            counteraction: counteraction(rates),
            carbAllowanceRate: perMinute(allowance),
            latest: now,
            insulinSensitivity: LoopQuantity(unit: .milligramsPerDeciliterPerInternationalUnit, doubleValue: 40),
            insulinModel: FixedInsulinModel(remaining: remaining),
            deliveries: deliveries ?? [bolus(10, minutesAgo: 90)],
            activeInsulin: units(activeInsulin),
            maxBolus: units(maxBolus),
            now: now
        )
    }

    // MARK: - Estimate

    func testEstimateIsTheMissingEffectOverTheShareShown() throws {
        // 2 mg/dL/min beyond the carbs for 60 min = 120 mg/dL; at 40 mg/dL/U that is 3 U, which is the 40 % shown
        let result = try XCTUnwrap(estimate(rates: Array(repeating: 3, count: 12)))
        XCTAssertEqual(try XCTUnwrap(unitsValue(result.units)), 7.5, accuracy: 1e-9)
    }

    func testEstimateDatesTheLossBeforeTheRiseItCauses() throws {
        // The rise starts 60 min ago, so the loss is dated the detection lag earlier
        let result = try XCTUnwrap(estimate(rates: Array(repeating: 3, count: 12)))
        XCTAssertEqual(result.date, minutesAgo(90))
        XCTAssertEqual(LostInsulinEstimator.detectionLag, .minutes(30))
    }

    /// The share shown is measured from the loss, not from the rise: dating the loss at the rise would divide
    /// by a share near zero and inflate the estimate. The share only grows with time, so the estimate only shrinks.
    func testTheShareShownIsMeasuredFromTheLoss() throws {
        let model = RecordingInsulinModel(remaining: 0.6)
        _ = LostInsulinEstimator.estimate(
            counteraction: counteraction(Array(repeating: 3, count: 12)),
            carbAllowanceRate: perMinute(1),
            latest: now,
            insulinSensitivity: LoopQuantity(unit: .milligramsPerDeciliterPerInternationalUnit, doubleValue: 40),
            insulinModel: model,
            deliveries: [bolus(10, minutesAgo: 90)],
            activeInsulin: units(10),
            maxBolus: units(10),
            now: now
        )
        // 60 min of rise plus the 30 min lag, not the 60 min of rise alone
        XCTAssertEqual(model.asked, [.minutes(90)])
    }

    func testEstimateStartsAfterTheLastRateWithinTheCarbAllowance() throws {
        // The older half rises no faster than the carbs allow: the rise starts 30 min ago, 60 mg/dL = 1.5 U shown
        let result = try XCTUnwrap(estimate(rates: Array(repeating: 1, count: 6) + Array(repeating: 3, count: 6)))
        XCTAssertEqual(result.date, minutesAgo(60))
        XCTAssertEqual(try XCTUnwrap(unitsValue(result.units)), 3.75, accuracy: 1e-9)
    }

    func testNoEstimateWhileTheLatestRateIsWithinTheCarbAllowance() {
        XCTAssertNil(estimate(rates: Array(repeating: 3, count: 11) + [1]))
    }

    func testNoEstimateWhileTooLittleOfTheEffectHasShown() {
        XCTAssertNil(estimate(rates: Array(repeating: 3, count: 12), remaining: 0.76))
        XCTAssertNotNil(estimate(rates: Array(repeating: 3, count: 12), remaining: 0.75))
    }

    func testEstimateIsCappedByInsulinDeliveredLessLossAlreadyBooked() throws {
        // 2 U delivered 2 h before the loss, 1 U longer before the window; 0.5 U already booked as lost
        let deliveries = [bolus(1, minutesAgo: 90 + 200), bolus(2, minutesAgo: 90 + 120), bolus(-0.5, minutesAgo: 70)]
        let result = try XCTUnwrap(estimate(rates: Array(repeating: 3, count: 12), deliveries: deliveries))
        XCTAssertEqual(try XCTUnwrap(unitsValue(result.units)), 1.5, accuracy: 1e-9)
    }

    /// Insulin that has already acted cannot be made up for now, so the estimate never exceeds what is still active.
    func testEstimateIsCappedByInsulinOnBoard() throws {
        let result = try XCTUnwrap(estimate(rates: Array(repeating: 3, count: 12), activeInsulin: 3))
        XCTAssertEqual(try XCTUnwrap(unitsValue(result.units)), 3, accuracy: 1e-9)
    }

    func testNoEstimateWithoutInsulinOnBoard() {
        XCTAssertNil(estimate(rates: Array(repeating: 3, count: 12), activeInsulin: 0))
        XCTAssertNil(estimate(rates: Array(repeating: 3, count: 12), activeInsulin: -1))
    }

    func testEstimateIsCappedByMaxBolus() throws {
        let result = try XCTUnwrap(estimate(rates: Array(repeating: 3, count: 12), maxBolus: 4))
        XCTAssertEqual(try XCTUnwrap(unitsValue(result.units)), 4, accuracy: 1e-9)
    }

    func testEstimateRoundsDownToTwentiethsAndNeedsATenth() throws {
        // 1 mg/dL/min beyond the carbs for 5 min, all of it shown: 5 / 40 = 0.125 U
        let small = try XCTUnwrap(estimate(rates: [2], remaining: 0))
        XCTAssertEqual(try XCTUnwrap(unitsValue(small.units)), 0.1, accuracy: 1e-9)
        // 0.0875 U is below a tenth
        XCTAssertNil(estimate(rates: [1.7], remaining: 0))
    }

    func testNoEstimateWithoutInsulinDelivered() {
        XCTAssertNil(estimate(rates: Array(repeating: 3, count: 12), deliveries: []))
    }

    func testDeliveryCountsInProportionToTimeInTheWindow() {
        let basal = InsulinEffectMonitorInput.Delivery(start: minutesAgo(60), end: now, units: units(1))
        XCTAssertEqual(unitsValue(basal.units(from: minutesAgo(30), to: now)) ?? 0, 0.5, accuracy: 1e-9)
        let lost = InsulinEffectMonitorInput.Delivery(start: minutesAgo(20), end: minutesAgo(20), units: units(-0.4))
        XCTAssertEqual(unitsValue(lost.units(from: minutesAgo(30), to: now)) ?? 0, -0.4, accuracy: 1e-9)
        XCTAssertEqual(unitsValue(lost.units(from: minutesAgo(10), to: now)) ?? 1, 0, accuracy: 1e-9)
    }

    // MARK: - Monitor

    private func monitorInput(counteraction rate: Double, discrepancy: Double) -> InsulinEffectMonitorInput {
        let values = Array(repeating: 150.0, count: 8) + [155, 160, 165]
        let readings = values.enumerated().map { index, value in
            InsulinEffectMonitorInput.Reading(date: now.addingTimeInterval(-Double(values.count - 1 - index) * 300), glucose: LoopQuantity(unit: .milligramsPerDeciliter, doubleValue: value), trendRate: nil)
        }
        return InsulinEffectMonitorInput(
            now: now,
            readings: readings,
            counteraction: counteraction(Array(repeating: rate, count: 13)),
            discrepancies: [InsulinEffectMonitorInput.Change(end: now, change: LoopQuantity(unit: .milligramsPerDeciliter, doubleValue: discrepancy))],
            insulinOnBoard: units(2),
            carbsOnBoard: LoopQuantity(unit: .gram, doubleValue: 0),
            insulinSensitivity: LoopQuantity(unit: .milligramsPerDeciliterPerInternationalUnit, doubleValue: 40),
            carbRatio: LoopQuantity(unit: .gramsPerUnit, doubleValue: 10),
            deliveries: [bolus(4, minutesAgo: 120)],
            maxBolus: units(10),
            insulinModel: FixedInsulinModel(remaining: 0.5)
        )
    }

    func testMonitorEstimatesLostInsulinAtAttention() throws {
        let result = InsulinEffectMonitor.assess(monitorInput(counteraction: 3, discrepancy: 40), settings: InsulinEffectMonitorSettings())
        XCTAssertEqual(result.level, .attention)
        let lost = try XCTUnwrap(result.lostInsulin)
        // 3 mg/dL/min for 65 min, no carbs: 195 mg/dL, 9.75 U at half the effect shown,
        // capped at the 2 U still active (the 4 U delivered and the 10 U maximum bolus are higher)
        XCTAssertEqual(try XCTUnwrap(unitsValue(lost.units)), 2, accuracy: 1e-9)
        XCTAssertEqual(lost.date, minutesAgo(95))
    }

    func testMonitorDoesNotEstimateWhenAllIsAsExpected() {
        let result = InsulinEffectMonitor.assess(monitorInput(counteraction: 0.5, discrepancy: 0), settings: InsulinEffectMonitorSettings())
        XCTAssertEqual(result.level, .normal)
        XCTAssertNil(result.lostInsulin)
    }

    /// Below the highest level a rise has likelier explanations than a leak, carbs above all.
    func testMonitorDoesNotEstimateWhileOnlyWatching() {
        let result = InsulinEffectMonitor.assess(monitorInput(counteraction: 3, discrepancy: 0), settings: InsulinEffectMonitorSettings())
        XCTAssertEqual(result.level, .watch)
        XCTAssertNil(result.lostInsulin)
    }

    /// Carbs entered after the fact push the level down to watching, which takes the estimate with it,
    /// so the same rise is not dosed for twice.
    func testMonitorDoesNotEstimateWithCarbsOnBoard() {
        var input = monitorInput(counteraction: 3, discrepancy: 40)
        input.carbsOnBoard = LoopQuantity(unit: .gram, doubleValue: 30)
        let result = InsulinEffectMonitor.assess(input, settings: InsulinEffectMonitorSettings())
        XCTAssertEqual(result.level, .watch)
        XCTAssertNil(result.lostInsulin)
    }

    /// The estimate goes with the shown level: while the level is still held back, there is none.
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

    private func assessment(level: InsulinEffectLevel = .attention, glucose: Double = 200, estimate: Double? = 2) -> InsulinEffectAssessment {
        var assessment = InsulinEffectAssessment(level: level, signalLevel: level, date: now)
        assessment.glucose = LoopQuantity(unit: .milligramsPerDeciliter, doubleValue: glucose)
        assessment.lostInsulin = estimate.map { LostInsulinEstimate(date: minutesAgo(60), units: units($0)) }
        return assessment
    }

    private func entry(_ value: Double, bookedMinutesAgo minutes: Double, isAutomatic: Bool = true) -> LostInsulinEntry {
        LostInsulinEntry(id: UUID(), date: minutesAgo(minutes + 60), units: units(value), insulinType: .novolog, isAutomatic: isAutomatic, bookedDate: minutesAgo(minutes))
    }

    private func autoUnits(_ assessment: InsulinEffectAssessment, settings: InsulinEffectMonitorSettings? = nil, booked: [LostInsulinEntry] = []) -> Double? {
        unitsValue(LostInsulinAutoBooking.units(for: assessment, settings: settings ?? automaticSettings, booked: booked, now: now))
    }

    func testAutomaticBookingIsOffByDefault() {
        XCTAssertFalse(InsulinEffectMonitorSettings().automaticBookingEnabled)
        XCTAssertNil(autoUnits(assessment(), settings: InsulinEffectMonitorSettings()))
    }

    func testAutomaticBookingNeedsAttention() {
        XCTAssertNil(autoUnits(assessment(level: .watch)))
        XCTAssertEqual(autoUnits(assessment(level: .attention)) ?? 0, 1.5, accuracy: 1e-9)
    }

    func testAutomaticBookingNeedsAnEstimate() {
        XCTAssertNil(autoUnits(assessment(estimate: nil)))
    }

    func testAutomaticBookingNeedsTheGlucoseThreshold() {
        XCTAssertNil(autoUnits(assessment(glucose: 179)))
        XCTAssertNotNil(autoUnits(assessment(glucose: 180)))
    }

    func testAutomaticBookingIsCappedPerBooking() {
        XCTAssertEqual(autoUnits(assessment(estimate: 2)) ?? 0, 1.5, accuracy: 1e-9)
        XCTAssertEqual(autoUnits(assessment(estimate: 0.8)) ?? 0, 0.8, accuracy: 1e-9)
    }

    func testAutomaticBookingWaitsAfterAnyBooking() {
        XCTAssertNil(autoUnits(assessment(), booked: [entry(0.5, bookedMinutesAgo: 29, isAutomatic: false)]))
        XCTAssertNotNil(autoUnits(assessment(), booked: [entry(0.5, bookedMinutesAgo: 30, isAutomatic: false)]))
    }

    func testAutomaticBookingIsCappedPerPeriodCountingManualBookings() {
        let booked = [entry(1.5, bookedMinutesAgo: 170), entry(1, bookedMinutesAgo: 60, isAutomatic: false)]
        XCTAssertEqual(autoUnits(assessment(), booked: booked) ?? 0, 0.5, accuracy: 1e-9)
        // Older than the period: not counted
        XCTAssertEqual(autoUnits(assessment(), booked: [entry(3, bookedMinutesAgo: 181)]) ?? 0, 1.5, accuracy: 1e-9)
        XCTAssertNil(autoUnits(assessment(), booked: [entry(3, bookedMinutesAgo: 60)]))
    }

    func testAutomaticBookingNeedsTheMonitorOn() {
        var settings = automaticSettings
        settings.isEnabled = false
        XCTAssertNil(autoUnits(assessment(), settings: settings))
    }

    // MARK: - Doses

    func testEntryIsANegativeManualBolusAtTheLossTime() {
        let lost = entry(0.85, bookedMinutesAgo: 5)
        let dose = lost.doseEntry
        XCTAssertEqual(dose.type, .bolus)
        XCTAssertEqual(dose.startDate, lost.date)
        XCTAssertEqual(dose.endDate, lost.date)
        XCTAssertEqual(dose.volume, -0.85, accuracy: 1e-9)
        XCTAssertEqual(dose.automatic, false)
        XCTAssertEqual(dose.insulinType, .novolog)
        XCTAssertTrue(dose.isLostInsulin)
        XCTAssertTrue(dose.syncIdentifier?.hasPrefix(LostInsulinEntry.syncIdentifierPrefix) ?? false)
        XCTAssertFalse(DoseEntry(type: .bolus, startDate: now, value: 1, unit: .units).isLostInsulin)
    }

    func testLostInsulinIsLeftOutOfInsulinOnBoard() {
        let deliveredAt = minutesAgo(90)
        let lost = entry(0.5, bookedMinutesAgo: 0).doseEntry
        let doses = [
            LoopAlgorithm.BasalRelativeDose(type: .bolus, startDate: deliveredAt, endDate: deliveredAt, volume: 2),
            LoopAlgorithm.BasalRelativeDose(type: .bolus, startDate: deliveredAt, endDate: deliveredAt, volume: lost.volume)
        ]
        let oneUnit = [LoopAlgorithm.BasalRelativeDose(type: .bolus, startDate: deliveredAt, endDate: deliveredAt, volume: 1)]
        XCTAssertEqual(doses.insulinOnBoard(at: now), 1.5 * oneUnit.insulinOnBoard(at: now), accuracy: 1e-9)
    }

    func testAdjustedStoreAddsLostInsulinInDateOrder() async throws {
        let defaults = try XCTUnwrap(UserDefaults(suiteName: #function))
        defaults.removePersistentDomain(forName: #function)
        let lostStore = LostInsulinStore(defaults: defaults)
        let early = entry(0.5, bookedMinutesAgo: 60) // lost 120 min ago
        let late = entry(0.3, bookedMinutesAgo: 0) // lost 60 min ago
        let outside = entry(0.2, bookedMinutesAgo: 300)
        [late, early, outside].forEach { lostStore.add($0, now: now) }

        let base = StubDoseStore()
        base.doses = [
            DoseEntry(type: .bolus, startDate: minutesAgo(150), value: 1, unit: .units),
            DoseEntry(type: .bolus, startDate: minutesAgo(90), value: 2, unit: .units),
            DoseEntry(type: .bolus, startDate: minutesAgo(60), value: 3, unit: .units)
        ]
        let store = LostInsulinAdjustedDoseStore(base: base, lostInsulin: lostStore)

        let doses = try await store.getNormalizedDoseEntries(start: minutesAgo(200), end: nil)
        XCTAssertEqual(doses.map(\.volume), [1, -0.5, 2, 3, -0.3])
        XCTAssertEqual(base.requested?.start, minutesAgo(200))
        XCTAssertEqual(store.lastAddedPumpData, base.lastAddedPumpData)

        let ending = try await store.getNormalizedDoseEntries(start: minutesAgo(200), end: minutesAgo(100))
        XCTAssertEqual(ending.filter(\.isLostInsulin).map(\.volume), [-0.5])
    }

    func testLostInsulinCountsSeparatelyInDailyTotals() {
        let start = minutesAgo(600)
        let model = LoopAlgorithm.ExponentialInsulinModelPreset.rapidActingAdult
        let history = InsulinDeliveryHistory(
            doses: [
                SimpleInsulinDose(deliveryType: .bolus, automatic: false, startDate: minutesAgo(120), endDate: minutesAgo(120), volume: 4, insulinModel: model),
                SimpleInsulinDose(deliveryType: .bolus, automatic: false, startDate: minutesAgo(100), endDate: minutesAgo(100), volume: -1, insulinModel: model)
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
        let old = LostInsulinEntry(id: UUID(), date: now.addingTimeInterval(-LostInsulinStore.retention - 60), units: units(1), insulinType: nil, isAutomatic: false, bookedDate: now.addingTimeInterval(-LostInsulinStore.retention))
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
        settings.automaticBookingMaximumPerBooking = units(1)
        settings.automaticBookingPeriod = LoopQuantity(unit: .minute, doubleValue: 240)
        settings.automaticBookingMinimumGlucose = LoopQuantity(unit: .milligramsPerDeciliter, doubleValue: 200)
        let decoded = try JSONDecoder().decode(InsulinEffectMonitorSettings.self, from: JSONEncoder().encode(settings))
        XCTAssertEqual(decoded, settings)
    }
}
