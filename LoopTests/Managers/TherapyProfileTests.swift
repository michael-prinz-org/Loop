//
//  TherapyProfileTests.swift
//  LoopTests
//

import XCTest
import LoopKit
import LoopKitUI
@testable import Loop

final class TherapyProfileTests: XCTestCase {
    /// 2023-11-14 00:00:00 UTC
    private let t0 = Date(timeIntervalSince1970: 1_699_920_000)
    private let hour: TimeInterval = 3600

    private func profile(concentration: Int? = nil, isStandard: Bool? = nil) -> SavedTherapyProfile {
        SavedTherapyProfile(
            name: "Test",
            basalRateSchedule: BasalRateSchedule(dailyItems: [RepeatingScheduleValue(startTime: 0, value: 0.5), RepeatingScheduleValue(startTime: 3 * hour, value: 1.0)], timeZone: TimeZone(identifier: "UTC"))!,
            carbRatioSchedule: CarbRatioSchedule(unit: .gram, dailyItems: [RepeatingScheduleValue(startTime: 0, value: 10)], timeZone: TimeZone(identifier: "UTC"))!,
            insulinSensitivitySchedule: InsulinSensitivitySchedule(unit: .milligramsPerDeciliter, dailyItems: [RepeatingScheduleValue(startTime: 0, value: 50)], timeZone: TimeZone(identifier: "UTC"))!,
            isStandard: isStandard,
            maximumBasalRatePerHour: 3,
            maximumBolus: 10,
            insulinConcentration: concentration
        )
    }

    // MARK: Pod status

    func testPodActiveReadFromRawPumpManager() {
        XCTAssertEqual(PodStatus.podActive(rawPumpManager: nil), false)
        XCTAssertEqual(PodStatus.podActive(rawPumpManager: ["managerIdentifier": "Omni", "state": ["podState": ["address": 1]]]), true)
        XCTAssertEqual(PodStatus.podActive(rawPumpManager: ["managerIdentifier": "Omni", "state": [String: Any]()]), false)
        XCTAssertNil(PodStatus.podActive(rawPumpManager: ["managerIdentifier": "Minimed500", "state": [String: Any]()]))
    }

    func testPodStartReadFromRawPumpManager() {
        let omnipod: [String: Any] = ["managerIdentifier": "Omni", "state": ["podState": ["activatedAt": t0]]]
        XCTAssertEqual(PodStatus(rawPumpManager: omnipod), PodStatus(isActive: true, activatedAt: t0))
        XCTAssertEqual(PodStatus(rawPumpManager: ["managerIdentifier": "Omni", "state": ["podState": ["address": 1]]]), PodStatus(isActive: true, activatedAt: nil))
        XCTAssertEqual(PodStatus(rawPumpManager: ["managerIdentifier": "Omni", "state": [String: Any]()]), PodStatus(isActive: false, activatedAt: nil))
        XCTAssertEqual(PodStatus(rawPumpManager: ["managerIdentifier": "Minimed500", "state": [String: Any]()]), .unknown)
    }

    func testPodWakeUpsReadFromRawPumpManager() {
        let omnipod: [String: Any] = ["managerIdentifier": "Omni", "state": ["podWakeUpCount": 12, "lastPodWakeUpDate": t0]]
        let status = PodStatus(rawPumpManager: omnipod)
        XCTAssertEqual(status.wakeUpCount, 12)
        XCTAssertEqual(status.lastWakeUpDate, t0)
        XCTAssertNil(PodStatus(rawPumpManager: nil).wakeUpCount)
    }

    // MARK: Profiles

    func testProfileSavedForU200DecodesAsConcentrated() throws {
        let data = try JSONEncoder().encode(profile(concentration: 200))
        let decoded = try JSONDecoder().decode(SavedTherapyProfile.self, from: data)
        XCTAssertTrue(decoded.isConcentrated)
        XCTAssertEqual(decoded.concentrationLabel, "U200")
        XCTAssertFalse(profile().isConcentrated)
        XCTAssertFalse(profile(concentration: 100).isConcentrated)
    }

    func testCopyKeepsValuesWithNewIdentity() {
        let source = profile(isStandard: true)
        let copy = source.copy(named: "Copy")
        XCTAssertNotEqual(copy.id, source.id)
        XCTAssertEqual(copy.name, "Copy")
        XCTAssertFalse(copy.isStandardProfile)
        XCTAssertEqual(copy.basalRateSchedule, source.basalRateSchedule)
        XCTAssertEqual(copy.carbRatioSchedule, source.carbRatioSchedule)
        XCTAssertEqual(copy.insulinSensitivitySchedule, source.insulinSensitivitySchedule)
        XCTAssertEqual(copy.maximumBasalRatePerHour, source.maximumBasalRatePerHour)
        XCTAssertEqual(copy.maximumBolus, source.maximumBolus)
    }

    func testProfileForConcentratedInsulinCannotBeActivated() {
        let savedProfiles = UserDefaults.standard.savedTherapyProfiles
        let savedActiveID = UserDefaults.standard.activeSavedTherapyProfileID
        defer {
            UserDefaults.standard.savedTherapyProfiles = savedProfiles
            UserDefaults.standard.activeSavedTherapyProfileID = savedActiveID
        }
        let standard = profile(isStandard: true)
        let u200 = profile(concentration: 200)
        UserDefaults.standard.savedTherapyProfiles = [standard, u200]
        UserDefaults.standard.activeSavedTherapyProfileID = standard.id
        let model = SavedTherapyProfilesModel(liveViewModel: TherapySettingsViewModel(therapySettings: TherapySettings()))

        var result: Error?
        model.activate(u200) { result = $0 }

        guard case .concentratedInsulin("U200")? = result as? SavedTherapyProfileError else {
            return XCTFail("Expected concentratedInsulin, got \(String(describing: result))")
        }
        XCTAssertEqual(UserDefaults.standard.activeSavedTherapyProfileID, standard.id)
    }
}
