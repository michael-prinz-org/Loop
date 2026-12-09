//
//  StatusChartLayoutTests.swift
//  LoopTests
//
//  Copyright © 2026 LoopKit Authors. All rights reserved.
//

import XCTest
import LoopKit
@testable import Loop

/// The time span of the status screen's glucose and insulin delivery charts for each chart time window.
class StatusChartLayoutTests: XCTestCase {

    private let calendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        return calendar
    }()

    private let now = ISO8601DateFormatter().date(from: "2026-12-09T10:23:00Z")!

    /// An iPhone in portrait: 340 points for the plot, 794 in landscape.
    private let portraitPlotWidth: CGFloat = 340
    private let landscapePlotWidth: CGFloat = 794

    /// Insulin acting for 6 h 10 min rounds up to 7 hours of prediction.
    private let futureHours: Double = 7

    private func date(_ string: String) -> Date {
        ISO8601DateFormatter().date(from: string)!
    }

    private func makeLayout(_ window: StatusChartTimeWindow, plotWidth: CGFloat? = nil) -> StatusChartLayout {
        StatusChartLayout(
            window: window,
            now: now,
            plotWidth: plotWidth ?? portraitPlotWidth,
            landscapePlotWidth: landscapePlotWidth,
            futureHours: futureHours,
            calendar: calendar
        )
    }

    func testStandardWindowIsSizedToTheScreenAsBefore() {
        let layout = makeLayout(.standard)

        XCTAssertEqual(layout.contentStart, date("2026-12-08T10:00:00Z"))
        XCTAssertEqual(layout.visibleHours, 6)
        XCTAssertEqual(layout.contentHours, 31)
        XCTAssertEqual(layout.defaultLeadingDate, date("2026-12-09T08:00:00Z"))
        XCTAssertEqual(layout.latestLeadingDate, date("2026-12-09T08:00:00Z"))
        XCTAssertEqual(layout.axisStepHours, 1)
    }

    func testTwelveHoursShowTwelveHoursOfHistoryAndThePrediction() {
        let layout = makeLayout(.twelveHours)

        XCTAssertEqual(layout.defaultLeadingDate, date("2026-12-08T22:00:00Z"))
        XCTAssertEqual(layout.visibleHours, 20)
        XCTAssertEqual(layout.defaultLeadingDate.addingTimeInterval(.hours(layout.visibleHours)), date("2026-12-09T18:00:00Z"))
    }

    func testTwelveHoursScrollBackTwentyFourHoursAndStopAtTheNewestValues() {
        let layout = makeLayout(.twelveHours)

        XCTAssertEqual(layout.contentStart, date("2026-12-08T10:00:00Z"))
        XCTAssertEqual(layout.contentHours, 32)
        XCTAssertEqual(layout.latestLeadingDate, date("2026-12-08T22:00:00Z"))
    }

    func testTwentyFourHoursShowAllHistoryAndDoNotScroll() {
        let layout = makeLayout(.twentyFourHours)

        XCTAssertEqual(layout.contentStart, date("2026-12-08T10:00:00Z"))
        XCTAssertEqual(layout.visibleHours, 32)
        XCTAssertEqual(layout.contentHours, 32)
        XCTAssertEqual(layout.defaultLeadingDate, date("2026-12-08T10:00:00Z"))
        XCTAssertEqual(layout.latestLeadingDate, date("2026-12-08T10:00:00Z"))
    }

    func testLongWindowsShowTheSameHoursInLandscape() {
        XCTAssertEqual(makeLayout(.twelveHours, plotWidth: landscapePlotWidth).visibleHours, 20)
        XCTAssertEqual(makeLayout(.twentyFourHours, plotWidth: landscapePlotWidth).visibleHours, 32)
    }

    func testAxisLabelsSpreadOutUntilEachHasFiftyPoints() {
        // 340 / 20 h = 17 points an hour: every 3 hours.
        XCTAssertEqual(makeLayout(.twelveHours).axisStepHours, 3)
        // 340 / 32 h = 10.6 points an hour: every 6 hours.
        XCTAssertEqual(makeLayout(.twentyFourHours).axisStepHours, 6)
        // 794 / 20 h = 39.7 points an hour: every 2 hours.
        XCTAssertEqual(makeLayout(.twelveHours, plotWidth: landscapePlotWidth).axisStepHours, 2)
        // 794 / 32 h = 24.8 points an hour: 2 hours are 49.6 points, so every 3 hours.
        XCTAssertEqual(makeLayout(.twentyFourHours, plotWidth: landscapePlotWidth).axisStepHours, 3)
    }
}
