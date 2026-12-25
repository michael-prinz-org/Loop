//
//  InsulinEffectViews.swift
//  Loop
//
//  Detail and settings screens for the insulin effect monitor.
//

import SwiftUI
import HealthKit
import LoopCore
import LoopKit
import LoopKitUI

extension InsulinEffectLevel {
    func title(isEnabled: Bool) -> String {
        switch self {
        case .unknown:
            return isEnabled
                ? NSLocalizedString("Not available", comment: "Insulin effect status when there is not enough current data")
                : NSLocalizedString("Off", comment: "Insulin effect status when the monitor is turned off")
        case .normal:
            return NSLocalizedString("As expected", comment: "Insulin effect status when glucose behaves as expected")
        case .watch:
            return NSLocalizedString("Watch: rising faster than expected", comment: "Insulin effect status, first warning level")
        case .attention:
            return NSLocalizedString("Attention: insulin seems not to work", comment: "Insulin effect status, highest warning level")
        }
    }

    var color: UIColor {
        switch self {
        case .unknown: return .secondaryLabel
        case .normal: return .systemGreen
        case .watch: return .systemOrange
        case .attention: return .systemRed
        }
    }

    var symbolName: String {
        switch self {
        case .unknown: return "questionmark.circle"
        case .normal: return "checkmark.circle.fill"
        case .watch: return "exclamationmark.triangle.fill"
        case .attention: return "exclamationmark.octagon.fill"
        }
    }
}

extension InsulinEffectNotificationSettings.Levels {
    var title: String {
        switch self {
        case .off:
            return NSLocalizedString("Off", comment: "Insulin effect status when the monitor is turned off")
        case .attention:
            return NSLocalizedString("Only \"Attention\"", comment: "Insulin effect notifications for the highest warning level only")
        case .watchAndAttention:
            return NSLocalizedString("From \"Watch\"", comment: "Insulin effect notifications for both warning levels")
        }
    }
}

struct InsulinEffectDetailView: View {
    @EnvironmentObject private var displayGlucosePreference: DisplayGlucosePreference
    @Environment(\.dismissAction) private var dismiss

    let assessment: InsulinEffectAssessment

    var body: some View {
        NavigationView {
            List {
                Section(footer: Text(NSLocalizedString("Compares how glucose actually moves with what Loop expects from active insulin and carbs. It cannot tell missing insulin apart from more or faster carbs than entered. Display only; dosing is not changed.", comment: "Footer of the insulin effect detail screen"))) {
                    HStack(spacing: 12) {
                        Image(systemName: assessment.level.symbolName)
                            .font(.title2)
                            .foregroundColor(Color(assessment.level.color))
                        Text(assessment.level.title(isEnabled: UserDefaults.standard.insulinEffectMonitorSettings.isEnabled))
                            .font(.headline)
                    }
                    .padding(.vertical, 4)
                }

                if assessment.level.isWarning {
                    Section(header: Text(NSLocalizedString("What to check", comment: "Header of the insulin effect check list"))) {
                        Text(NSLocalizedString("Were the carbs entered correctly (amount and absorption time)?", comment: "Insulin effect check list item"))
                        Text(NSLocalizedString("Pod or site: wet, insulin smell, pain or redness?", comment: "Insulin effect check list item"))
                        Text(NSLocalizedString("Measure ketones if glucose stays high.", comment: "Insulin effect check list item"))
                        Text(NSLocalizedString("If in doubt, correct with a pen and replace the pod.", comment: "Insulin effect check list item"))
                    }
                }

                // Glucose, active insulin and active carbs are left out: the status screen already shows them.
                if assessment.level != .unknown {
                    Section(header: Text(NSLocalizedString("Measurements", comment: "Header of the insulin effect measurements"))) {
                        valueRow(NSLocalizedString("Sensor rise", comment: "Insulin effect measurement label"), rate(assessment.riseRate), signal: .fastRise)
                        valueRow(NSLocalizedString("Rise not explained by insulin", comment: "Insulin effect measurement label"), rate(assessment.counteractionRate), signal: .unexplainedRise)
                        valueRow(NSLocalizedString("Allowed for carbs", comment: "Insulin effect measurement label"), rate(assessment.carbAllowanceRate))
                        valueRow(NSLocalizedString("Above forecast (30 min)", comment: "Insulin effect measurement label"), glucose(assessment.discrepancy), signal: .aboveForecast)
                        valueRow(NSLocalizedString("Change in the last hour", comment: "Insulin effect measurement label"), glucose(assessment.hourChange), signal: .correctionNotWorking)
                        valueRow(NSLocalizedString("Expected from insulin (1 h)", comment: "Insulin effect measurement label"), glucose(assessment.expectedHourDrop.map { LoopQuantity(unit: $0.unit, doubleValue: -$0.doubleValue(for: $0.unit)) }), signal: .correctionNotWorking)
                    }
                }

                Section {
                    NavigationLink(destination: InsulinEffectMonitorSettingsView()) {
                        Text(NSLocalizedString("Settings", comment: "Link to the insulin effect monitor settings"))
                    }
                }
            }
            .insetGroupedListStyle()
            .navigationTitle(NSLocalizedString("Insulin Effect", comment: "Title of the insulin effect screens and status row"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button(NSLocalizedString("Done", comment: "Button that closes the insulin effect screen"), action: dismiss)
                }
            }
        }
    }

    private func valueRow(_ title: String, _ value: String, signal: InsulinEffectAssessment.Signal? = nil) -> some View {
        let isActive = signal.map { assessment.signals.contains($0) } ?? false
        return HStack {
            Text(title)
            Spacer()
            if isActive {
                Image(systemName: "exclamationmark.circle.fill")
                    .foregroundColor(Color(assessment.level.color))
            }
            Text(value)
                .foregroundColor(isActive ? Color(assessment.level.color) : .secondary)
        }
    }

    private func glucose(_ quantity: LoopQuantity?) -> String {
        guard let quantity else { return "–" }
        return displayGlucosePreference.format(quantity)
    }

    private func rate(_ rate: LoopQuantity?) -> String {
        guard let rate else { return "–" }
        return InsulinEffectMonitorSettingsView.rateLabel(rate, unit: displayGlucosePreference.unit)
    }
}

/// Shared so edits survive SwiftUI re-creating the settings screen; every change is saved immediately.
final class InsulinEffectMonitorSettingsStore: ObservableObject {
    static let shared = InsulinEffectMonitorSettingsStore()

    @Published var settings = UserDefaults.standard.insulinEffectMonitorSettings {
        didSet {
            UserDefaults.standard.insulinEffectMonitorSettings = settings
        }
    }

    @Published var notificationSettings = UserDefaults.standard.insulinEffectNotificationSettings {
        didSet {
            UserDefaults.standard.insulinEffectNotificationSettings = notificationSettings
        }
    }
}

struct InsulinEffectMonitorSettingsView: View {
    @EnvironmentObject private var displayGlucosePreference: DisplayGlucosePreference
    @ObservedObject private var store = InsulinEffectMonitorSettingsStore.shared

    var body: some View {
        List {
            Section(footer: Text(NSLocalizedString("Shows on the main screen and on the watch (\"!\") when glucose rises although insulin should lower it, e.g. because of a leaking pod. Display only; dosing is not changed.", comment: "Footer of the insulin effect monitor switch"))) {
                Toggle(NSLocalizedString("Insulin Effect Monitor", comment: "Switch that turns the insulin effect monitor on"), isOn: $store.settings.isEnabled)
            }

            Section(header: Text(NSLocalizedString("Notifications", comment: "Header of the insulin effect notification settings")),
                    footer: Text(NSLocalizedString("While a warning lasts, the notification repeats after the pause. A rise from \"Watch\" to \"Attention\" notifies at once. The notification disappears when glucose behaves as expected again.", comment: "Footer of the insulin effect notification settings"))) {
                Picker(NSLocalizedString("Notify", comment: "Picker for the insulin effect levels that send a notification"), selection: $store.notificationSettings.levels) {
                    ForEach(InsulinEffectNotificationSettings.Levels.allCases, id: \.self) { levels in
                        Text(levels.title).tag(levels)
                    }
                }
                Picker(NSLocalizedString("Pause Between Notifications", comment: "Picker for the least time between two insulin effect notifications"), selection: $store.notificationSettings.pause) {
                    ForEach(InsulinEffectNotificationSettings.pauseOptions, id: \.self) { pause in
                        Text(String(format: NSLocalizedString("%d min", comment: "Duration in minutes (1: number of minutes)"), Int(pause / 60))).tag(pause)
                    }
                }
                .disabled(store.notificationSettings.levels == .off)
            }
            .disabled(!store.settings.isEnabled)

            Section(footer: Text(NSLocalizedString("Lower values warn earlier but more often. A level is shown once it holds for two loop cycles in a row. \"Watch\" appears when one check is exceeded, \"Attention\" when they confirm each other or glucose above 180 mg/dL fell by at most a third of what the insulin of the last hour should have done. With more than 5 g of active carbs, at most \"Watch\".", comment: "Footer of the insulin effect monitor thresholds"))) {
                picker(NSLocalizedString("Sensor rise beyond carbs", comment: "Insulin effect threshold label"), \.riseRateThreshold, unit: .milligramsPerDeciliterPerMinute, options: stride(from: 0.5, through: 5, by: 0.25).map { $0 }) {
                    Self.rateLabel(LoopQuantity(unit: .milligramsPerDeciliterPerMinute, doubleValue: $0), unit: displayGlucosePreference.unit)
                }
                picker(NSLocalizedString("Unexplained rise", comment: "Insulin effect threshold label"), \.unexplainedRateThreshold, unit: .milligramsPerDeciliterPerMinute, options: stride(from: 0.5, through: 5, by: 0.25).map { $0 }) {
                    Self.rateLabel(LoopQuantity(unit: .milligramsPerDeciliterPerMinute, doubleValue: $0), unit: displayGlucosePreference.unit)
                }
                picker(NSLocalizedString("Above forecast", comment: "Insulin effect threshold label"), \.discrepancyThreshold, unit: .milligramsPerDeciliter, options: stride(from: 10, through: 100, by: 5).map { $0 }) {
                    displayGlucosePreference.format(LoopQuantity(unit: .milligramsPerDeciliter, doubleValue: $0))
                }
                picker(NSLocalizedString("Minimum active insulin", comment: "Insulin effect threshold label"), \.minimumInsulinOnBoard, unit: .internationalUnit, options: stride(from: 0.5, through: 5, by: 0.5).map { $0 }) {
                    String(format: "%.1f IU", locale: .current, $0)
                }
                picker(NSLocalizedString("Carbs absorbed within", comment: "Insulin effect threshold label"), \.carbAllowanceDuration, unit: .minute, options: stride(from: 60, through: 360, by: 30).map { $0 }) {
                    String(format: NSLocalizedString("%d min", comment: "Duration in minutes (1: number of minutes)"), Int($0))
                }
                Button(NSLocalizedString("Reset to Defaults", comment: "Button that resets the insulin effect thresholds")) {
                    store.settings = InsulinEffectMonitorSettings(isEnabled: store.settings.isEnabled)
                }
            }
            .disabled(!store.settings.isEnabled)
        }
        .insetGroupedListStyle()
        .navigationTitle(NSLocalizedString("Insulin Effect", comment: "Title of the insulin effect screens and status row"))
    }

    /// `options` and `label` are in `unit`.
    private func picker(_ title: String, _ keyPath: WritableKeyPath<InsulinEffectMonitorSettings, LoopQuantity>, unit: LoopUnit, options: [Double], label: @escaping (Double) -> String) -> some View {
        let selection = Binding<Double>(
            get: {
                let current = store.settings[keyPath: keyPath].doubleValue(for: unit)
                return options.min { abs($0 - current) < abs($1 - current) } ?? current
            },
            set: { store.settings[keyPath: keyPath] = LoopQuantity(unit: unit, doubleValue: $0) }
        )
        return ExpandableWheelPicker(title: Text(title), selection: selection, options: options, label: label)
    }

    /// `rate` in the per-minute form of the display glucose `unit`.
    static func rateLabel(_ rate: LoopQuantity, unit: LoopUnit) -> String {
        if unit == .millimolesPerLiter {
            let value = rate.doubleValue(for: .millimolesPerLiterPerMinute)
            return String(format: NSLocalizedString("%.2f mmol/L/min", comment: "Glucose rate in mmol/L per minute (1: value)"), locale: .current, value)
        }
        return String(format: NSLocalizedString("%.1f mg/dL/min", comment: "Glucose rate in mg/dL per minute (1: value)"), locale: .current, rate.doubleValue(for: .milligramsPerDeciliterPerMinute))
    }
}
