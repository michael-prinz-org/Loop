//
//  StatusChartsManager.swift
//  Loop
//
//  Copyright © 2019 LoopKit Authors. All rights reserved.
//

import Foundation
import LoopKit
import LoopUI
import LoopKitUI
import SwiftCharts


class StatusChartsManager: ChartsManager {
    enum ChartIndex: Int, CaseIterable {
        case glucose
        case dose
        case iob
        case cob
    }

    let glucose: PredictedGlucoseChart
    let dose: DoseChart
    let iob: IOBChart
    let cob: COBChart

    fileprivate var lastPredictedGlucoseValues: [GlucoseValue] = []

    init(colors: ChartColorPalette, settings: ChartSettings, traitCollection: UITraitCollection) {
        let glucose = PredictedGlucoseChart(predictedGlucoseBounds: FeatureFlags.predictedGlucoseChartClampEnabled ? .default : nil,
                                            yAxisStepSizeMGDLOverride: FeatureFlags.predictedGlucoseChartClampEnabled ? 40 : nil)
        let dose = DoseChart()
        let iob = IOBChart()
        let cob = COBChart()
        self.glucose = glucose
        self.dose = dose
        self.iob = iob
        self.cob = cob

        super.init(colors: colors, settings: settings, charts: ChartIndex.allCases.map({ (index) -> ChartProviding in
            switch index {
            case .glucose:
                return glucose
            case .dose:
                return dose
            case .iob:
                return iob
            case .cob:
                return cob
            }
        }), traitCollection: traitCollection)
    }
}

extension StatusChartsManager {
    func setGlucoseValues(_ glucoseValues: [GlucoseValue]) {
        glucose.setGlucoseValues(glucoseValues)
        invalidateChart(atIndex: ChartIndex.glucose.rawValue)
    }

    func setPredictedGlucoseValues(_ glucoseValues: [GlucoseValue]) {
        // Skip invalidating the chart when the prediction is unchanged to avoid needless redraws
        if glucoseValues.count == lastPredictedGlucoseValues.count,
           zip(glucoseValues, lastPredictedGlucoseValues).allSatisfy({ $0.startDate == $1.startDate && $0.quantity == $1.quantity })
        {
            return
        }
        lastPredictedGlucoseValues = glucoseValues
        glucose.setPredictedGlucoseValues(glucoseValues)
        invalidateChart(atIndex: ChartIndex.glucose.rawValue)
    }

    func setAlternatePredictedGlucoseValues(_ glucoseValues: [GlucoseValue]) {
        glucose.setAlternatePredictedGlucoseValues(glucoseValues)
        invalidateChart(atIndex: ChartIndex.glucose.rawValue)
    }

    func glucoseChart(withFrame frame: CGRect) -> Chart? {
        return chart(atIndex: ChartIndex.glucose.rawValue, frame: frame)
    }

    var targetGlucoseSchedule: GlucoseRangeSchedule? {
        get {
            return glucose.targetGlucoseSchedule
        }
        set {
            glucose.targetGlucoseSchedule = newValue
            invalidateChart(atIndex: ChartIndex.glucose.rawValue)
        }
    }

    var preMealOverride: TemporaryScheduleOverride? {
        get {
            return glucose.preMealOverride
        }
        set {
            glucose.preMealOverride = newValue
            invalidateChart(atIndex: ChartIndex.glucose.rawValue)
        }
    }

    var scheduleOverride: TemporaryScheduleOverride? {
        get {
            return glucose.scheduleOverride
        }
        set {
            glucose.scheduleOverride = newValue
            invalidateChart(atIndex: ChartIndex.glucose.rawValue)
        }
    }
}

extension StatusChartsManager {
    func setIOBValues(_ iobValues: [InsulinValue]) {
        iob.setIOBValues(iobValues)
        invalidateChart(atIndex: ChartIndex.iob.rawValue)
    }

    func iobChart(withFrame frame: CGRect, highlightLabelOffsetY: CGFloat) -> Chart? {
        return chart(atIndex: ChartIndex.iob.rawValue, frame: frame, highlightLabelOffsetY: highlightLabelOffsetY)
    }
}


extension StatusChartsManager {
    /// - Parameter maximumScheduledBasalRate: The highest rate of the basal schedule, in U/hour: the depth
    ///   of the chart below its zero line.
    /// - Parameter activityCurves: How each insulin type in `doseEntries` acts over time, for the bolus colors.
    func setDoseEntries(_ doseEntries: [DoseEntry], maximumScheduledBasalRate: Double?, activityCurves: [InsulinType?: InsulinActivityCurve]) {
        dose.doseEntries = doseEntries
        dose.maximumScheduledBasalRate = maximumScheduledBasalRate
        dose.activityCurves = activityCurves
        dose.activityDate = Date()
        invalidateChart(atIndex: ChartIndex.dose.rawValue)
    }

    /// Colors the boluses by their effect now. New doses can be up to a pod communication interval apart, so the
    /// colors are kept current without them, at most once a minute.
    func updateBolusActivity(now: Date = Date()) {
        guard abs(now.timeIntervalSince(dose.activityDate)) >= .minutes(1) else {
            return
        }
        dose.activityDate = now
        invalidateChart(atIndex: ChartIndex.dose.rawValue)
    }

    func doseChart(withFrame frame: CGRect) -> Chart? {
        return chart(atIndex: ChartIndex.dose.rawValue, frame: frame)
    }
}


extension StatusChartsManager {
    func setCOBValues(_ cobValues: [CarbValue]) {
        cob.setCOBValues(cobValues)
        invalidateChart(atIndex: ChartIndex.cob.rawValue)
    }

    func cobChart(withFrame frame: CGRect) -> Chart? {
        return chart(atIndex: ChartIndex.cob.rawValue, frame: frame)
    }
}


extension Array where Element == DoseEntry {
    /// Temp basals and suspensions with the scheduled basal rate they ran against, split where the
    /// schedule changes, so the insulin delivery chart can show how far basal was reduced. Before the
    /// upstream 3.17 merge DoseStore returned normalized doses annotated like this; it no longer does.
    /// Doses that already carry their scheduled rate are kept as they are.
    func withScheduledBasalRates(from schedule: BasalRateSchedule?) -> [DoseEntry] {
        guard let schedule else {
            return self
        }
        return withScheduledBasalRates { schedule.between(start: $0.startDate, end: $0.endDate) }
    }

    /// The same, with the basal rates that were in effect (for example the basal history with overrides applied).
    func withScheduledBasalRates(from history: [AbsoluteScheduleValue<Double>]) -> [DoseEntry] {
        withScheduledBasalRates { dose in
            history.filter { $0.endDate > dose.startDate && $0.startDate < dose.endDate }
        }
    }

    private func withScheduledBasalRates(segments: (DoseEntry) -> [AbsoluteScheduleValue<Double>]) -> [DoseEntry] {
        flatMap { dose -> [DoseEntry] in
            guard dose.type == .tempBasal || dose.type == .suspend,
                  dose.scheduledBasalRate == nil,
                  dose.endDate > dose.startDate
            else {
                return [dose]
            }
            let parts: [DoseEntry] = segments(dose).compactMap { item in
                guard var part = dose.trimmed(from: item.startDate, to: item.endDate, syncIdentifier: dose.syncIdentifier) else {
                    return nil
                }
                part.scheduledBasalRate = LoopQuantity(unit: .internationalUnitsPerHour, doubleValue: item.value)
                return part
            }
            return parts.isEmpty ? [dose] : parts
        }
    }
}
