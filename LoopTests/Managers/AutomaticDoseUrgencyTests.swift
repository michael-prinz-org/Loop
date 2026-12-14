//
//  AutomaticDoseUrgencyTests.swift
//  LoopTests
//
//  Which automatic doses bypass the pod communication interval (ADR 0001).
//

import XCTest
import LoopKit
import LoopCore
@testable import Loop

final class AutomaticDoseUrgencyTests: XCTestCase {
    private func runningTemp(_ unitsPerHour: Double, at now: Date) -> DoseEntry {
        DoseEntry(type: .tempBasal, startDate: now.addingTimeInterval(.minutes(-10)), endDate: now.addingTimeInterval(.minutes(20)), value: unitsPerHour, unit: .unitsPerHour)
    }

    private func urgency(_ basalAdjustment: TempBasalRecommendation?, bolusUnits: Double? = nil, runningTemp: DoseEntry?, at now: Date) -> AutomaticDoseUrgency {
        AutomaticDoseUrgency(basalAdjustment: basalAdjustment, bolusUnits: bolusUnits, runningTempBasal: runningTemp, scheduledBasalRate: 1.0, at: now)
    }

    func testSuspendIsUrgent() {
        let now = Date()
        let suspend = TempBasalRecommendation(unitsPerHour: 0, duration: .minutes(30))
        XCTAssertEqual(urgency(suspend, runningTemp: nil, at: now), .urgent)
        XCTAssertEqual(urgency(suspend, runningTemp: runningTemp(0.6, at: now), at: now), .urgent)
    }

    func testStoppingHighTempIsUrgent() {
        let now = Date()
        XCTAssertEqual(urgency(.cancel, runningTemp: runningTemp(2.5, at: now), at: now), .urgent)
        let lower = TempBasalRecommendation(unitsPerHour: 1.5, duration: .minutes(30))
        XCTAssertEqual(urgency(lower, runningTemp: runningTemp(2.5, at: now), at: now), .urgent)
    }

    func testModerateReductionCanWait() {
        let now = Date()
        let reduction = TempBasalRecommendation(unitsPerHour: 0.4, duration: .minutes(30))
        XCTAssertEqual(urgency(reduction, runningTemp: nil, at: now), .canWait)
        XCTAssertEqual(urgency(reduction, runningTemp: runningTemp(0.8, at: now), at: now), .canWait)
    }

    func testIncreaseCanWait() {
        let now = Date()
        let increase = TempBasalRecommendation(unitsPerHour: 2.0, duration: .minutes(30))
        XCTAssertEqual(urgency(increase, runningTemp: nil, at: now), .canWait)
        XCTAssertEqual(urgency(increase, runningTemp: runningTemp(0, at: now), at: now), .canWait)
        // Ending a zero temp returns to scheduled basal, which is an increase.
        XCTAssertEqual(urgency(.cancel, runningTemp: runningTemp(0, at: now), at: now), .canWait)
    }

    func testBolusCanWait() {
        let now = Date()
        XCTAssertEqual(urgency(nil, bolusUnits: 0.5, runningTemp: nil, at: now), .canWait)
    }

    func testNothingToSendIsNoDose() {
        let now = Date()
        // The running temp already serves: the cycle sends no temp basal command.
        XCTAssertEqual(urgency(nil, runningTemp: runningTemp(2.5, at: now), at: now), .noDose)
        XCTAssertEqual(urgency(nil, bolusUnits: 0, runningTemp: nil, at: now), .noDose)
    }

    func testIgnoresExpiredTemp() {
        let now = Date()
        let expired = DoseEntry(type: .tempBasal, startDate: now.addingTimeInterval(.minutes(-40)), endDate: now.addingTimeInterval(.minutes(-10)), value: 2.5, unit: .unitsPerHour)
        let lower = TempBasalRecommendation(unitsPerHour: 0.5, duration: .minutes(30))
        XCTAssertEqual(urgency(lower, runningTemp: expired, at: now), .canWait)
    }
}
