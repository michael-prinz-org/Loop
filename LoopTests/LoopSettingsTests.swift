//
//  LoopSettingsTests.swift
//  LoopTests
//
//  Created by Michael Pangburn on 3/1/20.
//  Copyright © 2020 LoopKit Authors. All rights reserved.
//
//  Upstream removed its tests from this file; these cover the fork's own settings: the pod
//  communication interval (ADR 0001) and the glucose display range.
//

import XCTest
import LoopCore
import LoopKit


class LoopSettingsTests: XCTestCase {
    func testPodCommunicationIntervalRawValueRoundTrip() {
        var settings = LoopSettings()
        settings.podCommunication.isIntervalEnabled = true
        settings.podCommunication.interval = .minutes(30)

        let restored = LoopSettings(rawValue: settings.rawValue)
        XCTAssertEqual(restored?.podCommunication.isIntervalEnabled, true)
        XCTAssertEqual(restored?.podCommunication.interval, .minutes(30))
    }

    func testPodCommunicationIntervalDefaults() {
        let settings = LoopSettings()
        XCTAssertFalse(settings.podCommunication.isIntervalEnabled)
        XCTAssertEqual(settings.podCommunication.interval, PodCommunicationSettings.defaultInterval)
    }

    func testPodCommunicationIntervalClampedOnDecode() {
        var raw = LoopSettings().rawValue
        // Stored under the earlier key name
        raw["customLoopInterval"] = TimeInterval.minutes(120)
        XCTAssertEqual(LoopSettings(rawValue: raw)?.podCommunication.interval, PodCommunicationSettings.maximumInterval)

        raw["customLoopInterval"] = TimeInterval.minutes(1)
        XCTAssertEqual(LoopSettings(rawValue: raw)?.podCommunication.interval, PodCommunicationSettings.minimumInterval)
    }

    func testStoredIntervalAboveThirtyMinutesBecomesThirty() {
        var raw = LoopSettings().rawValue
        // Up to 60 minutes could be chosen in earlier versions
        raw["customLoopIntervalEnabled"] = true
        raw["customLoopInterval"] = TimeInterval.minutes(60)

        let restored = LoopSettings(rawValue: raw)
        XCTAssertEqual(restored?.podCommunication.isIntervalEnabled, true)
        XCTAssertEqual(restored?.podCommunication.interval, .minutes(30))
    }

    func testSkipsRoutineSyncInBackgroundRawValueRoundTrip() {
        var settings = LoopSettings()
        settings.podCommunication.skipsRoutineSyncInBackground = true

        let restored = LoopSettings(rawValue: settings.rawValue)
        XCTAssertEqual(restored?.podCommunication.skipsRoutineSyncInBackground, true)
    }

    func testSkipsRoutineSyncInBackgroundDefaults() {
        let settings = LoopSettings()
        XCTAssertFalse(settings.podCommunication.skipsRoutineSyncInBackground)
    }

    func testPodCommunicationKeepsStoredKeyNames() {
        var settings = LoopSettings()
        settings.podCommunication = PodCommunicationSettings(isIntervalEnabled: true, interval: .minutes(20), skipsRoutineSyncInBackground: true)

        let raw = settings.rawValue
        XCTAssertEqual(raw["customLoopIntervalEnabled"] as? Bool, true)
        XCTAssertEqual(raw["customLoopInterval"] as? TimeInterval, .minutes(20))
        XCTAssertEqual(raw["suppressPodCommunicationInBackground"] as? Bool, true)
    }

    func testPodCommunicationIntervalClampedWhenSet() {
        var settings = PodCommunicationSettings()
        settings.interval = .minutes(120)
        XCTAssertEqual(settings.interval, PodCommunicationSettings.maximumInterval)
    }

    // MARK: - Glucose display range

    private func mgdL(_ value: Double) -> LoopQuantity {
        LoopQuantity(unit: .milligramsPerDeciliter, doubleValue: value)
    }

    func testGlucoseDisplayRangeDefaults() {
        let range = LoopSettings().glucoseDisplayRange
        XCTAssertEqual(range.urgentLow, 54)
        XCTAssertEqual(range.low, 70)
        XCTAssertEqual(range.high, 180)
        XCTAssertEqual(range.urgentHigh, 250)
    }

    func testGlucoseDisplayRangeRawValueRoundTrip() {
        var settings = LoopSettings()
        settings.glucoseDisplayRange = GlucoseDisplayRange(urgentLow: 60, low: 80, high: 160, urgentHigh: 300)

        let restored = LoopSettings(rawValue: settings.rawValue)
        XCTAssertEqual(restored?.glucoseDisplayRange, GlucoseDisplayRange(urgentLow: 60, low: 80, high: 160, urgentHigh: 300))
    }

    func testGlucoseDisplayRangeEnforcesOrdering() {
        let range = GlucoseDisplayRange(urgentLow: 100, low: 70, high: 60, urgentHigh: 50)
        XCTAssertEqual(range.urgentLow, 100)
        XCTAssertEqual(range.low, 101)
        XCTAssertEqual(range.high, 102)
        XCTAssertEqual(range.urgentHigh, 103)
    }

    func testGlucoseDisplayTierBoundaries() {
        let settings = LoopSettings()

        XCTAssertEqual(settings.glucoseDisplayTier(for: mgdL(53)), .urgent)
        XCTAssertEqual(settings.glucoseDisplayTier(for: mgdL(54)), .outOfRange)
        XCTAssertEqual(settings.glucoseDisplayTier(for: mgdL(69)), .outOfRange)
        XCTAssertEqual(settings.glucoseDisplayTier(for: mgdL(70)), .inRange)
        XCTAssertEqual(settings.glucoseDisplayTier(for: mgdL(179)), .inRange)
        XCTAssertEqual(settings.glucoseDisplayTier(for: mgdL(180)), .inRange)
        XCTAssertEqual(settings.glucoseDisplayTier(for: mgdL(181)), .outOfRange)
        XCTAssertEqual(settings.glucoseDisplayTier(for: mgdL(250)), .outOfRange)
        XCTAssertEqual(settings.glucoseDisplayTier(for: mgdL(251)), .urgent)
    }

    func testPredictedGlucoseTierUsesCorrectionRange() {
        let settings = LoopSettings()
        let correctionRange = GlucoseRangeSchedule(
            unit: .milligramsPerDeciliter,
            dailyItems: [RepeatingScheduleValue(startTime: 0, value: DoubleRange(minValue: 100, maxValue: 120))]
        )

        let date = Date()
        XCTAssertEqual(settings.glucoseDisplayTier(forPredicted: mgdL(110), at: date, correctionRange: correctionRange), .inRange)
        // Comfortably safe, but outside target: Loop does not expect to land in range.
        XCTAssertEqual(settings.glucoseDisplayTier(forPredicted: mgdL(98), at: date, correctionRange: correctionRange), .outOfRange)
        XCTAssertEqual(settings.glucoseDisplayTier(forPredicted: mgdL(53), at: date, correctionRange: correctionRange), .urgent)
        XCTAssertEqual(settings.glucoseDisplayTier(forPredicted: mgdL(260), at: date, correctionRange: correctionRange), .urgent)
    }

    func testPredictedGlucoseTierWithoutCorrectionRangeUsesDisplayRange() {
        let settings = LoopSettings()
        let date = Date()
        XCTAssertEqual(settings.glucoseDisplayTier(forPredicted: mgdL(98), at: date, correctionRange: nil), .inRange)
        XCTAssertEqual(settings.glucoseDisplayTier(forPredicted: mgdL(200), at: date, correctionRange: nil), .outOfRange)
    }

    func testTrendTier() {
        XCTAssertEqual(GlucoseTrend.flat.displayTier, .inRange)
        XCTAssertEqual(GlucoseTrend.up.displayTier, .outOfRange)
        XCTAssertEqual(GlucoseTrend.down.displayTier, .outOfRange)
        XCTAssertEqual(GlucoseTrend.upUp.displayTier, .urgent)
        XCTAssertEqual(GlucoseTrend.downDownDown.displayTier, .urgent)
    }

    func testGlucoseDisplayRangeCodableRoundTrip() throws {
        let range = GlucoseDisplayRange(urgentLow: 60, low: 80, high: 160, urgentHigh: 300)
        let restored = try JSONDecoder().decode(GlucoseDisplayRange.self, from: JSONEncoder().encode(range))
        XCTAssertEqual(restored, range)
    }

    func testLiveActivitySettingsDecodeIgnoresFormerColourLimits() throws {
        var settings = LiveActivitySettings()
        settings.mode = .small
        settings.addPredictiveLine = false

        var json = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(settings)) as? [String: Any])
        json["useLimits"] = true
        json["upperLimitChartMg"] = 200.0
        json["lowerLimitChartMg"] = 70.0
        json["upperLimitChartMmol"] = 11.0
        json["lowerLimitChartMmol"] = 3.9

        let restored = try JSONDecoder().decode(LiveActivitySettings.self, from: JSONSerialization.data(withJSONObject: json))
        XCTAssertTrue(restored.enabled)
        XCTAssertEqual(restored.mode, .small)
        XCTAssertFalse(restored.addPredictiveLine)
    }
}
