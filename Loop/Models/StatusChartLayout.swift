//
//  StatusChartLayout.swift
//  Loop
//
//  Copyright © 2026 LoopKit Authors. All rights reserved.
//

import Foundation
import CoreGraphics
import LoopCore
import LoopKit

/// How many hours the status screen's glucose and insulin delivery charts show across the screen.
///
/// The cases are in the order of the control's segments: 24h, 12h, Default.
enum StatusChartTimeWindow: String, CaseIterable {
    /// 24 hours of history and the glucose prediction.
    case twentyFourHours
    /// 12 hours of history and the glucose prediction.
    case twelveHours
    /// Sized to the screen: the recent hours and the glucose prediction.
    case standard

    /// The hours of history across the screen; `nil` when the screen width decides.
    var historyHours: Double? {
        switch self {
        case .standard:
            return nil
        case .twelveHours:
            return 12
        case .twentyFourHours:
            return 24
        }
    }

    var title: String {
        switch self {
        case .standard:
            return NSLocalizedString("Default", comment: "The chart time window sized to the screen: recent glucose and the prediction")
        case .twelveHours:
            return NSLocalizedString("12h", comment: "The chart time window of 12 hours of history and the prediction")
        case .twentyFourHours:
            return NSLocalizedString("24h", comment: "The chart time window of 24 hours of history and the prediction")
        }
    }
}

/// The time span of the status screen's glucose and insulin delivery charts: which hours are drawn, which are in view and where scrolling stops.
///
/// The charts are drawn wider than the screen and scroll back in time; both charts share this layout.
struct StatusChartLayout {
    /// The first date drawn.
    let contentStart: Date
    /// The hours across the visible chart width.
    let visibleHours: Double
    /// The hours across the whole scrollable chart.
    let contentHours: Double
    /// The first date in view until the user scrolls.
    let defaultLeadingDate: Date
    /// The latest first date in view: scrolling towards the prediction stops here.
    let latestLeadingDate: Date
    /// Hours between the time axis labels.
    let axisStepHours: Int

    /// The narrowest an hour may be in the standard window, and the least room for a time axis label.
    static let minimumWidthPerHour = LoopConstants.minimumChartWidthPerHour
    /// How far back the charts scroll; well within the stores' local cache.
    static let scrollableHistory: TimeInterval = .hours(24)
    /// In the standard window, the recent history that stays in view while scrolling towards the prediction.
    static let alwaysVisibleHistory: TimeInterval = .hours(2)
    /// The hours between time axis labels to choose from, as few as fit.
    static let axisStepHourChoices = [1, 2, 3, 4, 6]

    /// - Parameters:
    ///   - plotWidth: The width of the charts' plot area on screen now.
    ///   - landscapePlotWidth: The width of the plot area in landscape.
    ///   - futureHours: The hours of glucose prediction, rounded up.
    init(window: StatusChartTimeWindow, now: Date, plotWidth: CGFloat, landscapePlotWidth: CGFloat, futureHours: Double, calendar: Calendar = .current) {
        let startOfHour = { (date: Date) -> Date in
            calendar.nextDate(after: date, matching: DateComponents(minute: 0), matchingPolicy: .strict, direction: .backward) ?? date
        }
        let scrollableStart = startOfHour(now.addingTimeInterval(-Self.scrollableHistory))

        let visibleStart: Date
        let contentEnd: Date
        if let historyHours = window.historyHours {
            // The history and the whole prediction, in any orientation.
            visibleStart = startOfHour(now.addingTimeInterval(.hours(-historyHours)))
            visibleHours = historyHours + futureHours + 1
            contentEnd = visibleStart.addingTimeInterval(.hours(visibleHours))
            contentStart = min(visibleStart, scrollableStart)
            latestLeadingDate = visibleStart
            defaultLeadingDate = visibleStart
        } else {
            // As many hours as fit the screen, the recent ones before the prediction; the chart ends where landscape ends.
            let dateRange = { (width: CGFloat) -> (start: Date, hours: Double) in
                let totalHours = floor(Double(width / Self.minimumWidthPerHour))
                let historyHours = max(LoopConstants.statusChartMinimumHistoryDisplay.hours, totalHours - futureHours)
                return (startOfHour(now.addingTimeInterval(.hours(-historyHours))), totalHours)
            }
            let visible = dateRange(plotWidth)
            let landscape = dateRange(landscapePlotWidth)
            visibleStart = visible.start
            visibleHours = max(1, visible.hours)
            contentEnd = landscape.start.addingTimeInterval(.hours(landscape.hours))
            contentStart = min(landscape.start, scrollableStart)
            latestLeadingDate = startOfHour(now.addingTimeInterval(-Self.alwaysVisibleHistory))
            defaultLeadingDate = min(visibleStart, latestLeadingDate)
        }
        contentHours = max(visibleHours, contentEnd.timeIntervalSince(contentStart).hours)

        let hourWidth = plotWidth / CGFloat(visibleHours)
        axisStepHours = Self.axisStepHourChoices.first { CGFloat($0) * hourWidth >= Self.minimumWidthPerHour } ?? Self.axisStepHourChoices.last!
    }
}
