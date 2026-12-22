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

    /// The level's name alone, for a picker.
    var shortTitle: String {
        switch self {
        case .unknown:
            return NSLocalizedString("Not available", comment: "Insulin effect status when there is not enough current data")
        case .normal:
            return NSLocalizedString("As expected", comment: "Insulin effect status when glucose behaves as expected")
        case .watch:
            return NSLocalizedString("Watch", comment: "Name of the first insulin effect warning level")
        case .attention:
            return NSLocalizedString("Attention", comment: "Name of the highest insulin effect warning level")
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

struct InsulinEffectDetailView: View {
    @EnvironmentObject private var displayGlucosePreference: DisplayGlucosePreference
    @Environment(\.dismissAction) private var dismiss

    let assessment: InsulinEffectAssessment
    let lostInsulinBooking: LostInsulinBooking

    @State private var isBookingLostInsulin = false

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

                if UserDefaults.standard.insulinEffectMonitorSettings.isEnabled {
                    lostInsulinSection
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
            .sheet(isPresented: $isBookingLostInsulin) {
                // The presenting screen closes this sheet with the whole insulin effect screen
                LostInsulinBookingView(booking: lostInsulinBooking, now: Date())
                    .environmentObject(displayGlucosePreference)
            }
        }
    }

    private var lostInsulinSection: some View {
        let estimate = lostInsulinBooking.estimate()
        let alreadyBooked = lostInsulinBooking.alreadyBooked()
        let explanation = estimate == nil
            ? NSLocalizedString("Insulin that leaked out never arrived. Booking it takes it out of active insulin, so Loop doses for it. Book only what you are sure did not arrive.", comment: "Footer of the lost insulin section without an estimate")
            : NSLocalizedString("Estimated from the rise that neither insulin nor the entered carbs explain, matched against the insulin delivered from 3 hours before the leak until now, and never more than the insulin still active or the maximum bolus. It errs low and cannot tell lost insulin apart from missing carbs, stress or illness. Booking takes it out of active insulin, so Loop doses for it.", comment: "Footer of the lost insulin section with an estimate")
        let levelNote = NSLocalizedString("The level above leaves booked insulin out of account: it keeps warning as long as glucose does not respond, because the pod may still be leaking. Only the estimate takes it into account.", comment: "Added to the footer of the lost insulin section while lost insulin is booked")
        let footer = alreadyBooked == nil ? explanation : explanation + "\n\n" + levelNote
        return Section(header: Text(NSLocalizedString("Lost Insulin", comment: "Header of the lost insulin section")), footer: Text(footer)) {
            if let alreadyBooked {
                HStack {
                    Text(NSLocalizedString("Already booked (6 h)", comment: "Label of the lost insulin booked within the last six hours"))
                    Spacer()
                    Text(LostInsulinEntry.formatted(alreadyBooked))
                        .foregroundColor(.secondary)
                }
            }
            if let estimate {
                HStack {
                    Text(NSLocalizedString("Estimated lost", comment: "Label of the lost insulin estimate"))
                    Spacer()
                    Text(String(format: NSLocalizedString("%1$@ leaking since %2$@", comment: "Lost insulin estimate (1: amount of insulin, 2: time)"),
                                LostInsulinEntry.formatted(estimate.units),
                                estimate.date.formatted(date: .omitted, time: .shortened)))
                        .foregroundColor(.secondary)
                }
            }
            Button(NSLocalizedString("Book Lost Insulin…", comment: "Button that opens booking of lost insulin")) {
                isBookingLostInsulin = true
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
}

struct InsulinEffectMonitorSettingsView: View {
    @EnvironmentObject private var displayGlucosePreference: DisplayGlucosePreference
    @ObservedObject private var store = InsulinEffectMonitorSettingsStore.shared

    /// From it on, a correction that does not bring glucose down counts as not working; in the user's glucose unit
    private var correctionGlucose: String {
        displayGlucosePreference.format(InsulinEffectMonitor.correctionGlucose)
    }

    /// With more active carbs the monitor shows at most "Watch" and estimates no lost insulin
    private var maximumCarbs: String {
        QuantityFormatter(for: .gram).string(from: InsulinEffectMonitor.maximumCarbsOnBoard) ?? ""
    }

    var body: some View {
        List {
            Section(footer: Text(NSLocalizedString("Shows on the main screen and on the watch (\"!\") when glucose rises although insulin should lower it, e.g. because of a leaking pod. The monitor itself changes no dosing; only lost insulin that you or the automatic booking book does.", comment: "Footer of the insulin effect monitor switch"))) {
                Toggle(NSLocalizedString("Insulin Effect Monitor", comment: "Switch that turns the insulin effect monitor on"), isOn: $store.settings.isEnabled)
            }

            Section(footer: Text(String(
                format: NSLocalizedString("Lower values warn earlier but more often. A level is shown once it holds for two loop cycles in a row. \"Watch\" appears when one check is exceeded, \"Attention\" when they confirm each other or glucose at or above %1$@ fell by at most a third of what the insulin of the last hour should have done. With more than %2$@ of active carbs, at most \"Watch\".", comment: "Footer of the insulin effect monitor thresholds (1: glucose, 2: amount of carbs)"),
                correctionGlucose, maximumCarbs
            ))) {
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
                    // The thresholds above only; the lost insulin settings below stay
                    let defaults = InsulinEffectMonitorSettings()
                    store.settings.riseRateThreshold = defaults.riseRateThreshold
                    store.settings.unexplainedRateThreshold = defaults.unexplainedRateThreshold
                    store.settings.discrepancyThreshold = defaults.discrepancyThreshold
                    store.settings.minimumInsulinOnBoard = defaults.minimumInsulinOnBoard
                    store.settings.carbAllowanceDuration = defaults.carbAllowanceDuration
                }
            }
            .disabled(!store.settings.isEnabled)

            Section(
                header: Text(NSLocalizedString("Lost Insulin", comment: "Header of the lost insulin section")),
                footer: Text(String(
                    format: NSLocalizedString("From a warning level on, and with at most %1$@ of active carbs, the monitor estimates how much insulin was lost. Once booked, it is taken out of active insulin and Loop doses for it. The notification opens the insulin effect screen, where you can book it. With automatic booking on, it is sent only when a limit kept Loop from booking.", comment: "Footer of the lost insulin notification switch (1: amount of carbs)"),
                    maximumCarbs
                ))
            ) {
                Toggle(NSLocalizedString("Notify When Insulin Seems Lost", comment: "Switch for the lost insulin notification"), isOn: $store.settings.lostInsulinNotificationsEnabled)
                Picker(NSLocalizedString("Notify from", comment: "Label of the level from which lost insulin is notified"), selection: $store.settings.lostInsulinNotificationLevel) {
                    ForEach([InsulinEffectLevel.watch, .attention], id: \.self) { level in
                        Text(level.shortTitle).tag(level)
                    }
                }
                .disabled(!store.settings.lostInsulinNotificationsEnabled)
            }
            .disabled(!store.settings.isEnabled)

            Section(footer: Text(String(
                format: NSLocalizedString("Loop books the estimate on its own only at \"Attention\" and while a correction is visibly not working: glucose at or above %1$@ has fallen by at most a third of what the insulin of the last hour should have done. On top of that, at or above the glucose threshold and within these limits; manual bookings count against them, and so do automatic bookings you deleted. The higher dose follows at the next pod communication. A false alarm (carbs not entered, stress, illness, sensor error) leads to extra insulin.", comment: "Footer of the automatic lost insulin booking settings (1: glucose)"),
                correctionGlucose
            ))) {
                Toggle(NSLocalizedString("Book Automatically", comment: "Switch for automatic lost insulin booking"), isOn: $store.settings.automaticBookingEnabled)
                Group {
                    Toggle(NSLocalizedString("Notify After Booking", comment: "Switch for the notification after an automatic lost insulin booking"), isOn: $store.settings.automaticBookingNotificationsEnabled)
                    picker(NSLocalizedString("Maximum per booking", comment: "Automatic lost insulin booking limit label"), \.automaticBookingMaximumPerBooking, unit: .internationalUnit, options: stride(from: 0.25, through: 5, by: 0.25).map { $0 }) {
                        LostInsulinEntry.formatted(LoopQuantity(unit: .internationalUnit, doubleValue: $0))
                    }
                    picker(NSLocalizedString("Maximum per period", comment: "Automatic lost insulin booking limit label"), \.automaticBookingMaximumPerPeriod, unit: .internationalUnit, options: stride(from: 0.5, through: 10, by: 0.5).map { $0 }) {
                        LostInsulinEntry.formatted(LoopQuantity(unit: .internationalUnit, doubleValue: $0))
                    }
                    picker(NSLocalizedString("Period", comment: "Automatic lost insulin booking limit label"), \.automaticBookingPeriod, unit: .minute, options: stride(from: 60, through: 360, by: 30).map { $0 }) {
                        String(format: NSLocalizedString("%d min", comment: "Duration in minutes (1: number of minutes)"), Int($0))
                    }
                    picker(NSLocalizedString("Minimum time between bookings", comment: "Automatic lost insulin booking limit label"), \.automaticBookingMinimumInterval, unit: .minute, options: stride(from: 15, through: 120, by: 15).map { $0 }) {
                        String(format: NSLocalizedString("%d min", comment: "Duration in minutes (1: number of minutes)"), Int($0))
                    }
                    picker(NSLocalizedString("Book from glucose", comment: "Automatic lost insulin booking limit label"), \.automaticBookingMinimumGlucose, unit: .milligramsPerDeciliter, options: stride(from: 120, through: 300, by: 10).map { $0 }) {
                        displayGlucosePreference.format(LoopQuantity(unit: .milligramsPerDeciliter, doubleValue: $0))
                    }
                }
                .disabled(!store.settings.automaticBookingEnabled)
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
