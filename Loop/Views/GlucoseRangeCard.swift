//
//  GlucoseRangeCard.swift
//  Loop
//
//  Copyright © 2026 LoopKit Authors. All rights reserved.
//

import LoopCore
import LoopKit
import LoopKitUI
import SwiftUI

/// Shows a title and the current value; tapping the row opens an inline wheel to change it.
struct ExpandableWheelPicker<Value: Hashable>: View {
    let title: Text
    @Binding var selection: Value
    let options: [Value]
    let label: (Value) -> String

    @Environment(\.isEnabled) private var isEnabled
    @State private var isExpanded = false

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Button {
                withAnimation {
                    isExpanded.toggle()
                }
            } label: {
                HStack {
                    title
                        .foregroundColor(.primary)
                    Spacer()
                    Text(label(selection))
                        .foregroundColor(isExpanded ? .accentColor : .secondary)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            if isExpanded && isEnabled {
                Picker("", selection: $selection) {
                    ForEach(options, id: \.self) { option in
                        Text(label(option)).tag(option)
                    }
                }
                .pickerStyle(.wheel)
                .labelsHidden()
            }
        }
        .onChange(of: isEnabled) { enabled in
            if !enabled {
                isExpanded = false
            }
        }
    }
}

/// Glucose display thresholds, shown as a card at the end of Therapy Settings.
struct GlucoseRangeCard: View {
    @EnvironmentObject private var displayGlucosePreference: DisplayGlucosePreference

    @Binding var range: GlucoseDisplayRange

    var body: some View {
        let bounds = LoopSettings.glucoseDisplayRangeBounds
        return VStack(alignment: .leading, spacing: 10) {
            Text(NSLocalizedString("Glucose Range", comment: "Title text for the glucose range editor"))
                .font(.headline)
            DescriptiveText(label: NSLocalizedString("These thresholds colour glucose values in every glucose chart, the current glucose, the Live Activity and on the Apple Watch. They do not change dosing.", comment: "Descriptive text for general glucose range"))
            Divider()
            row(NSLocalizedString("Urgent Low", comment: "Glucose display range threshold label"), keyPath: \.urgentLow, from: bounds.lowerBound, through: range.low - step)
            Divider()
            row(NSLocalizedString("Low", comment: "Glucose display range threshold label"), keyPath: \.low, from: range.urgentLow + step, through: range.high - step)
            Divider()
            row(NSLocalizedString("High", comment: "Glucose display range threshold label"), keyPath: \.high, from: range.low + step, through: range.urgentHigh - step)
            Divider()
            row(NSLocalizedString("Urgent High", comment: "Glucose display range threshold label"), keyPath: \.urgentHigh, from: range.high + step, through: bounds.upperBound)
        }
    }

    /// One display step (1 mg/dL or 0.1 mmol/L) in mg/dL.
    private var step: Double {
        displayGlucosePreference.unit == .millimolesPerLiter
            ? LoopQuantity(unit: .millimolesPerLiter, doubleValue: 0.1).doubleValue(for: .milligramsPerDeciliter)
            : 1
    }

    private func row(_ title: String, keyPath: WritableKeyPath<GlucoseDisplayRange, Double>, from lower: Double, through upper: Double) -> some View {
        let options = values(from: lower, through: upper, current: range[keyPath: keyPath])
        let selection = Binding<Double>(
            get: {
                let current = range[keyPath: keyPath]
                return options.min { abs($0 - current) < abs($1 - current) } ?? current
            },
            set: { newValue in
                var updated = range
                updated[keyPath: keyPath] = newValue
                range = GlucoseDisplayRange(urgentLow: updated.urgentLow,
                                            low: updated.low,
                                            high: updated.high,
                                            urgentHigh: updated.urgentHigh)
            }
        )
        return ExpandableWheelPicker(
            title: Text(title),
            selection: selection,
            options: options,
            label: { displayGlucosePreference.format(LoopQuantity(unit: .milligramsPerDeciliter, doubleValue: $0)) }
        )
    }

    /// Values on the display unit's grid between `lower` and `upper`, in mg/dL.
    private func values(from lower: Double, through upper: Double, current: Double) -> [Double] {
        let unit = displayGlucosePreference.unit
        let stepsPerUnit = unit == .millimolesPerLiter ? 10.0 : 1.0
        let first = (LoopQuantity(unit: .milligramsPerDeciliter, doubleValue: lower).doubleValue(for: unit) * stepsPerUnit).rounded(.up)
        let last = (LoopQuantity(unit: .milligramsPerDeciliter, doubleValue: upper).doubleValue(for: unit) * stepsPerUnit).rounded(.down)
        guard first <= last else {
            return [current]
        }
        return stride(from: first, through: last, by: 1).map {
            LoopQuantity(unit: unit, doubleValue: $0 / stepsPerUnit).doubleValue(for: .milligramsPerDeciliter)
        }
    }
}
