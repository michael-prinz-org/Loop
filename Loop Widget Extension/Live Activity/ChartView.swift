//
//  ChartValues.swift
//  Loop Widget Extension
//
//  Created by Bastiaan Verhaar on 25/06/2024.
//  Copyright © 2024 LoopKit Authors. All rights reserved.
//

import Foundation
import HealthKit
import LoopCore
import LoopKit
import LoopUI
import SwiftUI
import Charts

@available(iOS 16.2, *)
struct ChartView: View {
    private let glucoseSampleData: [ChartValues]
    private let hasPrediction: Bool
    private let predictionRuns: [GlucoseLineRun<ChartValues, GlucoseDisplayTier>]
    private let glucoseRanges: [GlucoseRangeValue]
    private let preset: Preset?
    private let yAxisMarks: [Double]

    // Infer chartable increment from yAxisMarks: mmol/L values are always below 40, mg/dL above 54.
    private var chartableIncrement: Double { (yAxisMarks.max() ?? 100) < 40 ? 1.0/25.0 : 1.0 }

    // When min == max the rectangle has zero height and is invisible. Mirror the main app's
    // doubleRangeWithMinimumIncrement logic by expanding by one chartable increment each side.
    private func adjustedRange(min minValue: Double, max maxValue: Double) -> (min: Double, max: Double) {
        guard (maxValue - minValue) < .ulpOfOne else { return (minValue, maxValue) }
        return (minValue - 3 * chartableIncrement, maxValue + 3 * chartableIncrement)
    }

    init(glucoseSamples: [GlucoseSampleAttributes], predicatedGlucose: [Double], predicatedStartDate: Date?, predicatedInterval: TimeInterval?, glucoseDisplayRange: GlucoseDisplayRange, isMmol: Bool, glucoseRanges: [GlucoseRangeValue], preset: Preset?, yAxisMarks: [Double]) {
        let tier = ChartView.tier(glucoseDisplayRange: glucoseDisplayRange, isMmol: isMmol)
        self.glucoseSampleData = ChartValues.convert(data: glucoseSamples, tier: tier)
        let predicatedData = ChartValues.convert(
            data: predicatedGlucose,
            startDate: predicatedStartDate ?? Date.now,
            interval: predicatedInterval ?? .minutes(5),
            tier: tier
        )
        self.hasPrediction = !predicatedData.isEmpty
        self.predictionRuns = GlucoseLine.runs(of: predicatedData, style: \.tier)
        self.preset = preset
        self.glucoseRanges = glucoseRanges
        self.yAxisMarks = yAxisMarks
    }

    init(glucoseSamples: [GlucoseSampleAttributes], glucoseDisplayRange: GlucoseDisplayRange, isMmol: Bool, glucoseRanges: [GlucoseRangeValue], preset: Preset?, yAxisMarks: [Double]) {
        let tier = ChartView.tier(glucoseDisplayRange: glucoseDisplayRange, isMmol: isMmol)
        self.glucoseSampleData = ChartValues.convert(data: glucoseSamples, tier: tier)
        self.hasPrediction = false
        self.predictionRuns = []
        self.preset = preset
        self.glucoseRanges = glucoseRanges
        self.yAxisMarks = yAxisMarks
    }

    /// The tier of a value in the activity's display unit.
    private static func tier(glucoseDisplayRange: GlucoseDisplayRange, isMmol: Bool) -> (Double) -> GlucoseDisplayTier {
        let unit: LoopUnit = isMmol ? .millimolesPerLiter : .milligramsPerDeciliter
        return { glucoseDisplayRange.tier(for: LoopQuantity(unit: unit, doubleValue: $0)) }
    }

    var body: some View {
        Chart {
                if let preset = self.preset, (preset.minValue > 0 || preset.maxValue > 0), hasPrediction, preset.endDate > Date.now.addingTimeInterval(.hours(-6)) {
                    let (presetMin, presetMax) = adjustedRange(min: preset.minValue, max: preset.maxValue)
                    RectangleMark(
                        xStart: .value("Start", preset.startDate),
                        xEnd: .value("End", preset.endDate),
                        yStart: .value("Preset override", presetMin),
                        yEnd: .value("Preset override", presetMax)
                    )
                    .foregroundStyle(.primary)
                    .opacity(0.6)
                }

                ForEach(glucoseRanges, id: \.self) { item in
                    let (rangeMin, rangeMax) = adjustedRange(min: item.minValue, max: item.maxValue)
                    RectangleMark(
                        xStart: .value("Start", item.startDate),
                        xEnd: .value("End", item.endDate),
                        yStart: .value("Glucose range", rangeMin),
                        yEnd: .value("Glucose range", rangeMax)
                    )
                    .foregroundStyle(.primary)
                    .opacity(item.isOverride ? 0.6 : 0.3)
                }

                ForEach(glucoseSampleData) { item in
                    PointMark (x: .value("Date", item.x),
                               y: .value("Glucose level", item.y)
                    )
                    .symbolSize(10)
                    .foregroundStyle(Color(uiColor: item.tier.chartColor))
                }

                // Each stretch of the prediction in the colour of its later value, as on the watch
                ForEach(Array(predictionRuns.enumerated()), id: \.offset) { index, run in
                    ForEach(run.elements) { item in
                        LineMark (x: .value("Date", item.x),
                                  y: .value("Glucose level", item.y),
                                  series: .value("Prediction", index)
                        )
                        .lineStyle(StrokeStyle(lineWidth: 2, dash: [6, 5]))
                        .foregroundStyle(Color(uiColor: run.style.chartColor))
                    }
                }
            }
        .chartPlotStyle { plotContent in
            plotContent
                .background(.cyan.opacity(0.15))
                .overlay(alignment: .topTrailing) {
                    if let preset = self.preset, preset.endDate > Date.now {
                        Group {
                            if let symbolName = preset.iconSystemSymbolName {
                                Text(Image(systemName: symbolName)) + Text(" ") + Text(preset.title)
                            } else {
                                Text(preset.title)
                            }
                        }
                        .font(.footnote)
                        .padding(.trailing, 4)
                        .padding(.top, 2)
                    }
                }
        }
            .chartLegend(.hidden)
            .chartYScale(domain: [yAxisMarks.first ?? 0, yAxisMarks.last ?? 0])
            .chartYAxis {
                AxisMarks(values: yAxisMarks)
            }
            .chartYAxis {
                AxisMarks(position: .leading) { _ in
                    AxisValueLabel().foregroundStyle(Color.primary)
                    AxisGridLine(stroke: .init(lineWidth: 0.1, dash: [2, 3]))
                        .foregroundStyle(Color.primary)
                }
            }
        .chartXAxis {
            AxisMarks(position: .automatic, values: .stride(by: .hour)) { _ in
                AxisValueLabel(format: .dateTime.hour(.twoDigits(amPM: .narrow)), anchor: .top)
                    .foregroundStyle(Color.primary)
                AxisGridLine(stroke: .init(lineWidth: 0.1, dash: [2, 3]))
                    .foregroundStyle(Color.primary)
            }
        }
    }
}

struct ChartValues: Identifiable {
    public let id: UUID
    public let x: Date
    public let y: Double
    public let tier: GlucoseDisplayTier

    init(x: Date, y: Double, tier: GlucoseDisplayTier) {
        self.id = UUID()
        self.x = x
        self.y = y
        self.tier = tier
    }

    static func convert(data: [Double], startDate: Date, interval: TimeInterval, tier: (Double) -> GlucoseDisplayTier) -> [ChartValues] {
        let cutoff = adjustedChartEnd(startDate.addingTimeInterval(.hours(4)))

        return data.enumerated().filter { (index, item) in
            return startDate.addingTimeInterval(interval * Double(index)) < cutoff
        }.map { (index, item) in
            return ChartValues(
                x: startDate.addingTimeInterval(interval * Double(index)),
                y: item,
                tier: tier(item)
            )
        }
    }

    private static func adjustedChartEnd(_ date: Date) -> Date {
        let minute = Calendar.current.component(.minute, from: date)
        guard minute < 30 else { return date }
        let startOfHour = Calendar.current.dateInterval(of: .hour, for: date)!.start
        return startOfHour.addingTimeInterval(.minutes(30))
    }

    static func convert(data: [GlucoseSampleAttributes], tier: (Double) -> GlucoseDisplayTier) -> [ChartValues] {
        return data.map { item in
            return ChartValues(x: item.x, y: item.y, tier: tier(item.y))
        }
    }
}
