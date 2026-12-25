//
//  InsulinEffectNotifierTests.swift
//  LoopTests
//

import XCTest
import LoopCore
import LoopKit
@testable import Loop

final class InsulinEffectNotifierTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_699_920_000)

    private func action(
        _ level: InsulinEffectLevel,
        signalLevel: InsulinEffectLevel? = nil,
        levels: InsulinEffectNotificationSettings.Levels = .watchAndAttention,
        pauseMinutes: Double = 60,
        isMonitorEnabled: Bool = true,
        lastLevel: InsulinEffectLevel? = nil,
        lastMinutesAgo: Double = 0
    ) -> InsulinEffectNotifier.Action {
        InsulinEffectNotifier.action(
            for: InsulinEffectAssessment(level: level, signalLevel: signalLevel ?? level, date: now),
            isMonitorEnabled: isMonitorEnabled,
            settings: InsulinEffectNotificationSettings(levels: levels, pause: pauseMinutes * 60),
            lastSent: lastLevel.map { InsulinEffectNotifier.SentNotification(date: now.addingTimeInterval(-lastMinutesAgo * 60), level: $0) }
        )
    }

    func testDefaultsNotifyFromWatchWithAnHourBetween() {
        let settings = InsulinEffectNotificationSettings()
        XCTAssertEqual(settings.levels, .watchAndAttention)
        XCTAssertEqual(settings.pause, 60 * 60)
        XCTAssertTrue(InsulinEffectNotificationSettings.pauseOptions.contains(settings.pause))
    }

    func testChosenLevelsNotify() {
        XCTAssertEqual(action(.watch), .send)
        XCTAssertEqual(action(.attention), .send)
        XCTAssertEqual(action(.watch, levels: .attention), .none)
        XCTAssertEqual(action(.attention, levels: .attention), .send)
        XCTAssertEqual(action(.attention, levels: .off), .withdraw)
    }

    func testRemindsOnceThePauseIsOver() {
        XCTAssertEqual(action(.watch, lastLevel: .watch, lastMinutesAgo: 59), .none)
        XCTAssertEqual(action(.watch, lastLevel: .watch, lastMinutesAgo: 60), .send)
        XCTAssertEqual(action(.watch, pauseMinutes: 30, lastLevel: .watch, lastMinutesAgo: 30), .send)
        XCTAssertEqual(action(.attention, pauseMinutes: 120, lastLevel: .attention, lastMinutesAgo: 90), .none)
    }

    func testRiseToAttentionNotifiesDuringThePause() {
        XCTAssertEqual(action(.attention, lastLevel: .watch, lastMinutesAgo: 5), .send)
        XCTAssertEqual(action(.watch, lastLevel: .attention, lastMinutesAgo: 5), .none)
    }

    func testClockSetBackDoesNotHoldUpANotification() {
        XCTAssertEqual(action(.watch, lastLevel: .watch, lastMinutesAgo: -90), .send)
    }

    func testWithdrawsOnlyWhenGlucoseBehavesAsExpected() {
        XCTAssertEqual(action(.normal, lastLevel: .watch, lastMinutesAgo: 5), .withdraw)
        // Missing data says nothing about the insulin.
        XCTAssertEqual(action(.unknown, lastLevel: .watch, lastMinutesAgo: 5), .none)
        // The first warning after a data gap is still held back.
        XCTAssertEqual(action(.normal, signalLevel: .watch, lastLevel: .watch, lastMinutesAgo: 5), .none)
        XCTAssertEqual(action(.unknown, isMonitorEnabled: false, lastLevel: .watch, lastMinutesAgo: 5), .withdraw)
    }

    func testStoredValuesRoundTrip() throws {
        let settings = InsulinEffectNotificationSettings(levels: .attention, pause: 90 * 60)
        XCTAssertEqual(try JSONDecoder().decode(InsulinEffectNotificationSettings.self, from: JSONEncoder().encode(settings)), settings)

        let sent = InsulinEffectNotifier.SentNotification(date: now, level: .attention)
        XCTAssertEqual(try JSONDecoder().decode(InsulinEffectNotifier.SentNotification.self, from: JSONEncoder().encode(sent)), sent)
    }
}
