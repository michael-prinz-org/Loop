//
//  CalculatedProfileView.swift
//  Loop
//
//  TherapyOptimizer results and applying them to the therapy settings.
//

import SwiftUI
import LoopKit
import LoopKitUI

struct CalculatedProfileView: View {
    @ObservedObject private var optimizer = TherapyOptimizer.shared
    /// The live therapy settings, edited as in Therapy Settings.
    let therapySettingsViewModel: TherapySettingsViewModel
    @State private var showDeleteConfirmation = false
    @State private var pendingChange: CalculatedValueChange?
    @State private var message: String?

    private static let dateFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateStyle = .short
        formatter.timeStyle = .short
        return formatter
    }()

    var body: some View {
        List {
            Section(footer: Text(NSLocalizedString("Calculated from periods without carbs, overrides other than Pre-Meal (and 4 hours after), lows or unannounced meals and compared with the therapy settings, which are followed automatically when they change. The values change dosing only when you tap a value with at least 3 days of data to apply it to the therapy settings.", comment: "Footer explaining the calculated therapy profile"))) {
                Toggle(NSLocalizedString("Calculate Profile", comment: "Toggle that enables the therapy optimizer"), isOn: Binding(
                    get: { optimizer.state != nil },
                    set: { enabled in
                        if enabled {
                            optimizer.enable()
                        } else {
                            optimizer.disable()
                        }
                    }
                ))
                if optimizer.isProcessing {
                    HStack {
                        Text(NSLocalizedString("Calculating…", comment: "Shown while the therapy optimizer processes data"))
                        Spacer()
                        ProgressView()
                    }
                }
                if let error = optimizer.lastError {
                    Text(error).foregroundColor(.red)
                }
            }

            if let state = optimizer.state {
                statusSection(state)
                if let settings = CalculatedValuesSections.Reference(therapySettingsViewModel.therapySettings) {
                    CalculatedValuesSections(state: state, reference: settings, pendingChange: $pendingChange, message: $message)
                }
            }

            Section(footer: Text(NSLocalizedString("Collected data is kept when the calculation is turned off. Up to 90 days are stored, including Loop's original glucose, insulin and carb records, so values can be calculated again later.", comment: "Footer explaining that therapy optimizer data is kept"))) {
                Button(NSLocalizedString("Delete Collected Data", comment: "Button that deletes all therapy optimizer data"), role: .destructive) {
                    showDeleteConfirmation = true
                }
                .disabled(optimizer.storedDays == 0 && optimizer.state == nil)
            }
        }
        .listStyle(.insetGrouped)
        .navigationTitle(Text(NSLocalizedString("Calculated Profile", comment: "Title of the calculated therapy profile view")))
        .alert(NSLocalizedString("Delete Collected Data?", comment: "Title of the confirmation to delete therapy optimizer data"), isPresented: $showDeleteConfirmation) {
            Button(NSLocalizedString("Delete", comment: "Confirm deleting therapy optimizer data"), role: .destructive) {
                optimizer.deleteCollectedData()
            }
            Button(NSLocalizedString("Cancel", comment: "Cancel deleting therapy optimizer data"), role: .cancel) {}
        } message: {
            Text(NSLocalizedString("All stored days and calculated values are deleted. Only the last days still in Loop can be collected again.", comment: "Message of the confirmation to delete therapy optimizer data"))
        }
        .confirmationDialog(
            NSLocalizedString("Apply Calculated Value?", comment: "Title of the confirmation to apply a calculated value to the therapy settings"),
            isPresented: Binding(get: { pendingChange != nil }, set: { if !$0 { pendingChange = nil } }),
            titleVisibility: .visible,
            presenting: pendingChange
        ) { change in
            Button(NSLocalizedString("Apply", comment: "Button that applies a calculated value to the therapy settings")) {
                change.apply(to: therapySettingsViewModel) { error in
                    message = error?.localizedDescription
                }
            }
        } message: { change in
            Text(change.summary)
        }
        .alert(NSLocalizedString("Calculated Profile", comment: "Title of the calculated therapy profile view"), isPresented: Binding(get: { message != nil }, set: { if !$0 { message = nil } })) {
            Button(NSLocalizedString("OK", comment: "Dismiss a calculated profile message"), role: .cancel) {}
        } message: {
            Text(message ?? "")
        }
    }

    private func statusSection(_ state: TherapyOptimizerState) -> some View {
        Section {
            Picker(NSLocalizedString("Window", comment: "Picker for the therapy optimizer window length"), selection: Binding(
                get: { state.windowDays },
                set: { optimizer.setWindowDays($0) }
            )) {
                ForEach(TherapyOptimizerState.windowOptions, id: \.self) { days in
                    Text(String(format: NSLocalizedString("%d days", comment: "Therapy optimizer window option (1: number of days)"), days)).tag(days)
                }
            }
            valueRow(NSLocalizedString("Days of data", comment: "Number of days with collected therapy optimizer data"), "\(state.summaries.count)")
            valueRow(NSLocalizedString("Days stored for recalculation", comment: "Number of days of stored input the therapy optimizer can replay"), "\(optimizer.storedDays)")
            valueRow(NSLocalizedString("Last update", comment: "Date of the last therapy optimizer daily update"), state.lastDailyUpdate.map { Self.dateFormatter.string(from: $0) } ?? "–")
            valueRow(NSLocalizedString("Processed until", comment: "Date up to which data was processed by the therapy optimizer"), Self.dateFormatter.string(from: state.lastProcessedDate))

            Button(NSLocalizedString("Recalculate", comment: "Button that recalculates the therapy optimizer from history")) {
                optimizer.recalculate()
            }
            .disabled(optimizer.isProcessing)
        }
    }

    private func valueRow(_ title: String, _ value: String) -> some View {
        HStack {
            Text(title)
            Spacer()
            Text(value).foregroundColor(.secondary)
        }
    }
}

/// A calculated value the user tapped, waiting for confirmation.
struct CalculatedValueChange {
    enum Kind {
        case basal, sensitivity, carbRatio
    }

    enum Change {
        /// From the hour to the next full hour, in the schedule's own unit
        case value(Double, hour: Int)
        /// Every entry multiplied, keeping the schedule's shape
        case scale(Double)
    }

    enum ApplyError: LocalizedError {
        case invalidSchedule
        case aboveMaximumBasalRate(Double)
        case tooManyEntries(Int)
        case outsideLimits

        var errorDescription: String? {
            switch self {
            case .invalidSchedule:
                return NSLocalizedString("The calculated value could not be applied.", comment: "Error when a calculated value gives no valid schedule")
            case .aboveMaximumBasalRate(let maximum):
                return String(format: NSLocalizedString("The basal rate would be above the maximum basal rate of %.2f U/hr.", comment: "Error when a calculated basal rate exceeds the maximum basal rate (1: maximum)"), locale: .current, maximum)
            case .tooManyEntries(let maximum):
                return String(format: NSLocalizedString("The pump allows at most %d basal rate entries.", comment: "Error when a calculated basal schedule has too many entries (1: maximum)"), maximum)
            case .outsideLimits:
                return NSLocalizedString("The value is outside the limits allowed in Therapy Settings.", comment: "Error when a calculated insulin sensitivity or carb ratio is outside the guardrails")
            }
        }
    }

    let kind: Kind
    let change: Change
    let summary: String

    /// The schedule items after the change, on the editors' grid.
    func changedItems(_ items: [RepeatingScheduleValue<Double>], sensitivityUnit: LoopUnit) -> [RepeatingScheduleValue<Double>] {
        switch change {
        case .value(let value, let hour):
            return TherapyOptimizerMath.settingValue(value, forHour: hour, in: items)
        case .scale(let factor):
            let stepsPerUnit: Double
            switch kind {
            case .basal: stepsPerUnit = TherapyOptimizerMath.basalStepsPerUnit
            case .sensitivity: stepsPerUnit = TherapyOptimizerMath.sensitivityStepsPerUnit(sensitivityUnit)
            case .carbRatio: stepsPerUnit = TherapyOptimizerMath.carbRatioStepsPerUnit
            }
            return items.map { RepeatingScheduleValue(startTime: $0.startTime, value: TherapyOptimizerMath.roundedToGrid($0.value * factor, stepsPerUnit: stepsPerUnit)) }
        }
    }

    /// Writes the change to the live therapy settings, as the Therapy Settings editors do: basal rates are
    /// synced to the pump first and only saved once the pump has them. `completion` runs on the main queue.
    func apply(to viewModel: TherapySettingsViewModel, completion: @escaping (Error?) -> Void) {
        let settings = viewModel.therapySettings
        /// Saves and reports this save's refusal only: `saveError` is never cleared by the view model.
        func save(_ operation: () -> Void) {
            viewModel.saveError = nil
            operation()
            completion(viewModel.saveError)
        }
        switch kind {
        case .basal:
            guard let schedule = settings.basalRateSchedule else {
                completion(ApplyError.invalidSchedule)
                return
            }
            let items = changedItems(schedule.items, sensitivityUnit: .milligramsPerDeciliter)
            if let maximum = settings.maximumBasalRatePerHour, items.contains(where: { $0.value > maximum + 1e-9 }) {
                completion(ApplyError.aboveMaximumBasalRate(maximum))
                return
            }
            // Values are on the 0.05 U/h grid; the pump rejects any rate it cannot deliver when syncing.
            if let maximumCount = viewModel.maximumBasalScheduleEntryCount, maximumCount > 0, items.count > maximumCount {
                completion(ApplyError.tooManyEntries(maximumCount))
                return
            }
            viewModel.syncBasalRateSchedule(items: items) { result in
                DispatchQueue.main.async {
                    switch result {
                    case .success(let synced):
                        save { viewModel.saveBasalRates(basalRates: synced) }
                    case .failure(let error):
                        completion(error)
                    }
                }
            }
        case .sensitivity:
            guard let schedule = settings.insulinSensitivitySchedule else {
                completion(ApplyError.invalidSchedule)
                return
            }
            let items = changedItems(schedule.items, sensitivityUnit: schedule.unit)
            let bounds = Guardrail.insulinSensitivity.absoluteBounds
            guard items.allSatisfy({ item in
                let milligramsPerDeciliter = LoopQuantity(unit: schedule.unit, doubleValue: item.value).doubleValue(for: .milligramsPerDeciliter)
                return bounds.contains(LoopQuantity(unit: .milligramsPerDeciliterPerInternationalUnit, doubleValue: milligramsPerDeciliter))
            }) else {
                completion(ApplyError.outsideLimits)
                return
            }
            guard let updated = InsulinSensitivitySchedule(unit: schedule.unit, dailyItems: items, timeZone: schedule.timeZone) else {
                completion(ApplyError.invalidSchedule)
                return
            }
            save { viewModel.saveInsulinSensitivitySchedule(insulinSensitivitySchedule: updated) }
        case .carbRatio:
            guard let schedule = settings.carbRatioSchedule else {
                completion(ApplyError.invalidSchedule)
                return
            }
            let items = changedItems(schedule.items, sensitivityUnit: .milligramsPerDeciliter)
            let bounds = Guardrail.carbRatio.absoluteBounds
            guard items.allSatisfy({ bounds.contains(LoopQuantity(unit: .gramsPerUnit, doubleValue: $0.value)) }) else {
                completion(ApplyError.outsideLimits)
                return
            }
            guard let updated = CarbRatioSchedule(unit: schedule.unit, dailyItems: items, timeZone: schedule.timeZone) else {
                completion(ApplyError.invalidSchedule)
                return
            }
            save { viewModel.saveCarbRatioSchedule(carbRatioSchedule: updated) }
        }
    }
}

/// Basal, insulin sensitivity and carb ratio tables comparing the calculated values with the therapy settings.
/// Tapping a row proposes the calculated value for the therapy settings.
struct CalculatedValuesSections: View {
    /// The therapy settings' schedules as hourly values: U/h, mg/dL/U and g/U.
    struct Reference {
        let basal: [Double]
        let basalItems: [RepeatingScheduleValue<Double>]
        let sensitivity: [Double]
        let sensitivityItems: [RepeatingScheduleValue<Double>]
        let sensitivityUnit: LoopUnit
        let carbRatio: [Double]
        let carbRatioItems: [RepeatingScheduleValue<Double>]

        init?(_ settings: TherapySettings) {
            guard let basal = settings.basalRateSchedule,
                  let sensitivity = settings.insulinSensitivitySchedule,
                  let carbRatio = settings.carbRatioSchedule
            else {
                return nil
            }
            self.basal = TherapyOptimizerMath.hourlyValues(basal.items)
            basalItems = basal.items
            self.sensitivity = TherapyOptimizerMath.hourlyValues(sensitivity.items).map {
                LoopQuantity(unit: sensitivity.unit, doubleValue: $0).doubleValue(for: .milligramsPerDeciliter)
            }
            sensitivityItems = sensitivity.items
            sensitivityUnit = sensitivity.unit
            self.carbRatio = TherapyOptimizerMath.hourlyValues(carbRatio.items)
            carbRatioItems = carbRatio.items
        }
    }

    let state: TherapyOptimizerState
    let reference: Reference
    @Binding var pendingChange: CalculatedValueChange?
    @Binding var message: String?

    var body: some View {
        basalSection
        sensitivitySection
        carbRatioSection
    }

    private var basalSection: some View {
        let estimates = (0..<24).map { state.basal.estimateFillingFromNeighbours($0) }
        // Hours without a value count with the therapy settings' rate.
        let total = (0..<24).reduce(0.0) { $0 + (estimates[$1].value ?? reference.basal[$1]) }
        return Section(
            header: header(NSLocalizedString("Basal Rates (U/hr)", comment: "Header of the calculated basal rates table")),
            footer: Text(NSLocalizedString("≈ is estimated from the neighbouring hours and can't be applied. – means too little data, usually because carbs are still being absorbed at this time on most days.", comment: "Footer explaining estimated and missing calculated basal rates"))
        ) {
            ForEach(0..<24, id: \.self) { hour in
                valuesRow(hourLabel(hour), start: reference.basal[hour], estimate: estimates[hour], dataDays: state.basal.dataDays[hour], format: "%.2f") {
                    offerApply(.basal, hour: hour, estimate: estimates[hour], dataDays: state.basal.dataDays[hour])
                }
            }
            valuesRow(NSLocalizedString("Total U/day", comment: "Row label for the total daily basal insulin"), start: reference.basal.reduce(0, +), estimate: .measured(total), dataDays: nil, format: "%.2f")
        }
    }

    private var sensitivitySection: some View {
        let unit = state.sensitivityUnit.localizedShortUnitString
        let format = state.sensitivityUnit == .milligramsPerDeciliter ? "%.0f" : "%.1f"
        let referenceAllDay = Self.mean(reference.sensitivity)
        return Section(header: header(String(format: NSLocalizedString("Insulin Sensitivities (%@/U)", comment: "Header of the calculated insulin sensitivities table (1: glucose unit)"), unit)), footer: derivedValuesFooter) {
            valuesRow(allDayLabel, start: state.displaySensitivity(referenceAllDay), estimate: state.sensitivity.allDayEstimate.map(state.displaySensitivity), dataDays: state.sensitivity.dataDaysAllDay, format: format) {
                offerScale(.sensitivity, calculatedAllDay: state.sensitivity.calculatedAllDay, referenceAllDay: referenceAllDay, dataDays: state.sensitivity.dataDaysAllDay)
            }
            ForEach(0..<24, id: \.self) { hour in
                let estimate = state.sensitivity.estimateFillingFromAllDay(hour)
                valuesRow(hourLabel(hour), start: state.displaySensitivity(reference.sensitivity[hour]), estimate: estimate.map(state.displaySensitivity), dataDays: state.sensitivity.dataDays[hour], format: format) {
                    offerApply(.sensitivity, hour: hour, estimate: estimate, dataDays: state.sensitivity.dataDays[hour])
                }
            }
        }
    }

    private var carbRatioSection: some View {
        let referenceAllDay = Self.mean(reference.carbRatio)
        return Section(header: header(NSLocalizedString("Carb Ratios (g/U)", comment: "Header of the calculated carb ratios table")), footer: derivedValuesFooter) {
            valuesRow(allDayLabel, start: referenceAllDay, estimate: state.carbRatio.allDayEstimate, dataDays: state.carbRatio.dataDaysAllDay, format: "%.1f") {
                offerScale(.carbRatio, calculatedAllDay: state.carbRatio.calculatedAllDay, referenceAllDay: referenceAllDay, dataDays: state.carbRatio.dataDaysAllDay)
            }
            ForEach(0..<24, id: \.self) { hour in
                let estimate = state.carbRatio.estimateFillingFromAllDay(hour)
                valuesRow(hourLabel(hour), start: reference.carbRatio[hour], estimate: estimate, dataDays: state.carbRatio.dataDays[hour], format: "%.1f") {
                    offerApply(.carbRatio, hour: hour, estimate: estimate, dataDays: state.carbRatio.dataDays[hour])
                }
            }
        }
    }

    private var derivedValuesFooter: Text {
        Text(NSLocalizedString("≈ is the therapy setting with the all-day change. Hours with little data also use the hours next to them. – means too little data.", comment: "Footer explaining derived and missing calculated sensitivities and carb ratios"))
    }

    private static func mean(_ values: [Double]) -> Double {
        values.isEmpty ? 0 : values.reduce(0, +) / Double(values.count)
    }

    private var allDayLabel: String {
        NSLocalizedString("All day", comment: "Row label for the all-day calculated value")
    }

    private func header(_ title: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title)
            Text(NSLocalizedString("Current · Calculated · Change · Days", comment: "Column legend of the calculated therapy tables"))
                .font(.caption2)
        }
    }

    private func hourLabel(_ hour: Int) -> String {
        String(format: "%02d:00", hour)
    }

    private func valuesRow(_ title: String, start: Double, estimate: TherapyOptimizerValues.Estimate, dataDays: Int?, format: String, onTap: (() -> Void)? = nil) -> some View {
        let isMeasured: Bool
        let prefix: String
        switch estimate {
        case .measured: (isMeasured, prefix) = (true, "")
        case .derived: (isMeasured, prefix) = (false, "≈ ")
        case .preliminary, .none: (isMeasured, prefix) = (false, "")
        }
        let valueText = estimate.value.map { prefix + String(format: format, locale: .current, $0) } ?? "–"
        let changeText = estimate.value.map { String(format: "%+.0f%%", start != 0 ? ($0 / start - 1) * 100 : 0) } ?? ""
        let row = HStack {
            Text(title)
                .frame(width: 64, alignment: .leading)
            Spacer()
            Text(String(format: format, locale: .current, start))
                .foregroundColor(.secondary)
            Text(valueText)
                .bold()
                .frame(minWidth: 48, alignment: .trailing)
            Text(changeText)
                .foregroundColor(.secondary)
                .frame(minWidth: 44, alignment: .trailing)
            Text(dataDays.map { "\($0)" } ?? "")
                .foregroundColor(.secondary)
                .frame(minWidth: 24, alignment: .trailing)
        }
        .font(.footnote.monospacedDigit())
        .opacity(isMeasured ? 1 : 0.5)
        .contentShape(Rectangle())
        return row.onTapGesture { onTap?() }
    }

    /// Asks before writing the calculated value, converted to the therapy settings' units.
    private func offerApply(_ kind: CalculatedValueChange.Kind, hour: Int, estimate: TherapyOptimizerValues.Estimate, dataDays: Int) {
        if case .derived = estimate {
            message = kind == .basal
                ? NSLocalizedString("This value is only estimated from the neighbouring hours and can't be applied.", comment: "Message when a basal rate interpolated from neighbouring hours is tapped")
                : NSLocalizedString("This value is only derived from the all-day change. Use the All day row to apply it.", comment: "Message when an hourly value derived from the all-day change is tapped")
            return
        }
        guard hasEnoughData(dataDays), case .measured(let calculated) = estimate else { return }
        let value: Double
        let items: [RepeatingScheduleValue<Double>]
        let valueText: String
        switch kind {
        case .basal:
            value = TherapyOptimizerMath.roundedToGrid(calculated, stepsPerUnit: TherapyOptimizerMath.basalStepsPerUnit)
            items = reference.basalItems
            valueText = String(format: "%.2f U/hr", locale: .current, value)
        case .sensitivity:
            let unit = reference.sensitivityUnit
            value = TherapyOptimizerMath.roundedToGrid(LoopQuantity(unit: .milligramsPerDeciliter, doubleValue: calculated).doubleValue(for: unit), stepsPerUnit: TherapyOptimizerMath.sensitivityStepsPerUnit(unit))
            items = reference.sensitivityItems
            valueText = String(format: unit == .milligramsPerDeciliter ? "%.0f %@/U" : "%.1f %@/U", locale: .current, value, unit.localizedShortUnitString)
        case .carbRatio:
            value = TherapyOptimizerMath.roundedToGrid(calculated, stepsPerUnit: TherapyOptimizerMath.carbRatioStepsPerUnit)
            items = reference.carbRatioItems
            valueText = String(format: "%.1f g/U", locale: .current, value)
        }
        guard abs(TherapyOptimizerMath.hourlyValues(items)[hour] - value) >= 1e-9 else {
            message = String(format: NSLocalizedString("The therapy settings already use %@.", comment: "Message when the calculated value already is in the therapy settings (1: value)"), valueText)
            return
        }
        let period = String(format: "%02d:00–%02d:00", hour, (hour + 1) % 24)
        var summary = String(format: NSLocalizedString("%1$@: %2$@", comment: "Summary of a value to apply to the therapy settings (1: time period, 2: value)"), period, valueText)
        if kind == .basal {
            summary += "\n" + NSLocalizedString("Basal rates are sent to the pump.", comment: "Note that applying a basal rate communicates with the pump")
        }
        pendingChange = CalculatedValueChange(kind: kind, change: .value(value, hour: hour), summary: summary)
    }

    /// The all-day change applied to every entry, so an hourly schedule keeps its shape.
    private func offerScale(_ kind: CalculatedValueChange.Kind, calculatedAllDay: Double, referenceAllDay: Double, dataDays: Int) {
        guard referenceAllDay > 0, hasEnoughData(dataDays) else { return }
        let factor = calculatedAllDay / referenceAllDay
        let percent = (factor - 1) * 100
        guard abs(percent) >= 0.5 else {
            message = NSLocalizedString("The therapy settings already match the calculated values.", comment: "Message when the all-day change is below 1 %")
            return
        }
        let summary = String(format: NSLocalizedString("All entries %+.0f %%; the hourly pattern is kept.", comment: "Summary of an all-day change to apply to the therapy settings (1: percent)"), percent)
        pendingChange = CalculatedValueChange(kind: kind, change: .scale(factor), summary: summary)
    }

    private func hasEnoughData(_ dataDays: Int) -> Bool {
        let required = TherapyOptimizerEngine.reliableHourDataDays
        guard dataDays < required else { return true }
        message = String(format: NSLocalizedString("This value is based on %1$d days of data; at least %2$d are needed to apply it.", comment: "Message when a calculated value has too little data to be applied (1: days of data, 2: required days)"), dataDays, required)
        return false
    }
}
