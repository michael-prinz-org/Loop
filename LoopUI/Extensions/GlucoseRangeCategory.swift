//
//  GlucoseRangeCategory.swift
//  LoopUI
//
//  Created by Nathaniel Hamming on 2020-07-28.
//  Copyright © 2020 LoopKit Authors. All rights reserved.
//

import HealthKit
import LoopKit
import LoopCore
import UIKit

extension GlucoseRangeCategory {
    public var glucoseColor: UIColor {
        switch self {
        case .high, .low, .aboveRange:
            return .systemOrange
        case .normal:
            return .freshColor
        case .urgentLow, .belowRange:
            return .critical
        }
    }
}

extension GlucoseDisplayTier {
    private static let inRangeChartColor = UIColor.systemGreen.withAlphaComponent(0.8)
    private static let outOfRangeChartColor = UIColor.systemOrange.withAlphaComponent(0.8)
    private static let urgentChartColor = UIColor.systemRed.withAlphaComponent(0.8)

    /// Colour of a glucose value on the phone, the same three tiers as on the Apple Watch.
    public var color: UIColor {
        switch self {
        case .inRange:
            return .systemGreen
        case .outOfRange:
            return .systemOrange
        case .urgent:
            return .systemRed
        }
    }

    /// Slightly translucent, as on the watch, so overlapping chart points stay readable.
    public var chartColor: UIColor {
        switch self {
        case .inRange:
            return Self.inRangeChartColor
        case .outOfRange:
            return Self.outOfRangeChartColor
        case .urgent:
            return Self.urgentChartColor
        }
    }
}

extension GlucoseDisplayRange {
    /// Chart colour of `quantity`, for `PredictedGlucoseChart.glucoseColor`.
    public func chartColor(for quantity: LoopQuantity) -> UIColor {
        tier(for: quantity).chartColor
    }
}

extension GlucoseTrend {
    public var loopTrendColor: UIColor {
        switch displayTier {
        case .inRange:
            return .freshColor
        case .outOfRange:
            return .systemOrange
        case .urgent:
            return .critical
        }
    }
}
