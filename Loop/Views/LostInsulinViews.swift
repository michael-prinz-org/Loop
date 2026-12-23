//
//  LostInsulinViews.swift
//  Loop
//
//  Lost insulin on the insulin effect screens and its settings, booking it, and one booked entry with its
//  delete button.
//

import SwiftUI
import LoopCore
import LoopKit
import LoopKitUI

/// What the insulin effect screen shows about lost insulin and needs to book it. Read when it is shown, not when the
/// screen opened: a booking made meanwhile changes all of it.
struct LostInsulinBooking {
    /// The monitor's current estimate; nil once lost insulin was booked or deleted, until the next loop cycle
    let estimate: () -> LostInsulinEstimate?
    /// What was booked as lost lately, or nil when nothing was
    let alreadyBooked: () -> LoopQuantity?
    /// The most insulin that can be booked as lost from a date on; nil while no loop cycle has run yet
    let maximumUnits: (Date) -> LoopQuantity?
    /// The doses a leak from that date on could have swallowed, youngest first
    let candidates: (Date) -> [LostInsulinEntry.Portion]
    /// Books lost insulin (units, leaking since)
    let book: (LoopQuantity, Date) -> Void
}

/// Lost insulin on the insulin effect screen: what is booked, the estimate, and the button that books it.
struct LostInsulinSection: View {
    @EnvironmentObject private var displayGlucosePreference: DisplayGlucosePreference

    let booking: LostInsulinBooking

    @State private var isBooking = false

    var body: some View {
        let estimate = booking.estimate()
        let alreadyBooked = booking.alreadyBooked()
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
                isBooking = true
            }
            .sheet(isPresented: $isBooking) {
                // The presenting screen closes this sheet with the whole insulin effect screen
                LostInsulinBookingView(booking: booking, now: Date())
                    .environmentObject(displayGlucosePreference)
            }
        }
    }
}

/// Amount and time of lost insulin, prefilled with the monitor's estimate when there is one.
struct LostInsulinBookingView: View {
    @Environment(\.dismiss) private var dismiss

    /// How far back the loss can be dated
    static let maximumAge: TimeInterval = .hours(6)

    let booking: LostInsulinBooking
    let now: Date

    /// Typed in, like the bolus amount
    @State private var enteredString: String
    @State private var date: Date
    @FocusState private var amountFocused: Bool

    /// Not the bolus screen's formatter: that one shows three decimals and rounds down, so 1.15 U became 1.149.
    private static let amountFormatter = LostInsulinEntry.amountFormatter()

    init(booking: LostInsulinBooking, now: Date) {
        self.booking = booking
        self.now = now
        let estimate = booking.estimate()
        let estimated = estimate?.units.doubleValue(for: .internationalUnit)
        _enteredString = State(initialValue: estimated.flatMap { Self.amountFormatter.string(from: $0) } ?? "")
        _date = State(initialValue: estimate?.date ?? now)
    }

    private var enteredAmount: Double {
        Self.amountFormatter.number(from: enteredString)?.doubleValue ?? 0
    }

    /// Nil while no loop cycle has run yet, so nothing can be booked.
    private var maximumAmount: Double? {
        booking.maximumUnits(date)?.doubleValue(for: .internationalUnit)
    }

    private var isMoreThanPossible: Bool {
        // The maximum can sit a rounding error below the amount typed in
        enteredAmount > (maximumAmount ?? 0) + LostInsulinEstimator.negligible
    }

    private func units(_ amount: Double) -> LoopQuantity {
        LoopQuantity(unit: .internationalUnit, doubleValue: amount)
    }

    /// Where the entered amount would be taken from, per half hour, youngest first. Empty while nothing valid is entered.
    private var takenOff: [LostInsulinEntry.HalfHour] {
        guard enteredAmount > 0, !isMoreThanPossible else { return [] }
        return LostInsulinEntry.halfHours(of: LostInsulinEstimator.spread(enteredAmount, over: booking.candidates(date)))
    }

    private var footer: String {
        guard let maximumAmount else {
            return NSLocalizedString("Waiting for the next loop cycle: until it has run, Loop does not know which doses could have been lost.", comment: "Footer of the lost insulin booking screen before the first loop cycle")
        }
        return String(
            format: NSLocalizedString("At most %1$@: never more than what the pod delivered from 3 hours before that time until now, the insulin still active, or the maximum bolus. Insulin given in the last half hour or so is left out — it has not had time to show whether it arrived, and booking it would only cancel a correction you just gave. The amount is spread over the remaining doses in proportion to what each delivered, because a leak loses the same share of everything that runs through it, so active insulin drops by that same share of what those doses still hold. After booking, the bolus screen opens with Loop's recommendation, which then includes the lost insulin.", comment: "Footer of the lost insulin booking screen (1: largest amount that can be booked)"),
            LostInsulinEntry.formatted(units(maximumAmount))
        )
    }

    var body: some View {
        NavigationView {
            List {
                Section(footer: Text(footer)) {
                    amountRow
                    DatePicker(
                        NSLocalizedString("Leaking since", comment: "Label of the time from which insulin was lost"),
                        selection: $date,
                        in: now.addingTimeInterval(-Self.maximumAge)...now,
                        displayedComponents: .hourAndMinute
                    )
                    if isMoreThanPossible, let maximumAmount {
                        Text(String(
                            format: NSLocalizedString("More than the %1$@ that can have been lost since then.", comment: "Warning on the lost insulin booking screen (1: largest amount that can be booked)"),
                            LostInsulinEntry.formatted(units(maximumAmount))
                        ))
                        .font(.callout)
                        .foregroundColor(.critical)
                    }
                }

                let takenOff = self.takenOff
                if !takenOff.isEmpty {
                    LostInsulinTakenOffSection(halfHours: takenOff)
                }

                Section {
                    Button(NSLocalizedString("Book and Open Bolus", comment: "Button that books lost insulin and opens the bolus screen")) {
                        amountFocused = false
                        booking.book(units(enteredAmount), date)
                    }
                    .disabled(enteredAmount <= 0 || isMoreThanPossible)
                }
            }
            .insetGroupedListStyle()
            .navigationTitle(NSLocalizedString("Lost Insulin", comment: "Header of the lost insulin section"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarLeading) {
                    Button(NSLocalizedString("Cancel", comment: "Button that cancels booking lost insulin")) {
                        dismiss()
                    }
                }
                ToolbarItemGroup(placement: .keyboard) {
                    Spacer()
                    Button(NSLocalizedString("Done", comment: "Button that closes the keyboard")) {
                        amountFocused = false
                    }
                }
            }
        }
    }

    private var amountRow: some View {
        HStack {
            Text(NSLocalizedString("Amount", comment: "Label of the lost insulin amount"))
            Spacer()
            HStack(alignment: .firstTextBaseline) {
                TextField(Self.amountFormatter.string(from: 0.0) ?? "0", text: $enteredString)
                    .keyboardType(.decimalPad)
                    .textInputAutocapitalization(.never)
                    .disableAutocorrection(true)
                    .font(.title)
                    .multilineTextAlignment(.trailing)
                    .foregroundColor(.loopAccent)
                    .focused($amountFocused)
                    .onChange(of: enteredString) { _, newValue in
                        let limited = String(LostInsulinEntry.limitingDecimals(
                            of: newValue, decimalSeparator: Self.amountFormatter.decimalSeparator
                        ).prefix(5))
                        if limited != newValue {
                            enteredString = limited
                        }
                    }
                Text(QuantityFormatter(for: .internationalUnit).localizedUnitStringWithPlurality())
                    .foregroundColor(Color(.secondaryLabel))
            }
        }
    }
}

/// One booked entry, from the insulin delivery log.
struct LostInsulinEntryDetailView: View {
    @Environment(\.dismiss) private var dismiss

    let entry: LostInsulinEntry
    let onDelete: (LostInsulinEntry) async -> Void

    @State private var isConfirmingDelete = false

    var body: some View {
        List {
            Section(footer: Text(NSLocalizedString("Delivered by the pod but never arrived. Loop leaves it out of active insulin. Deleting it counts the insulin as active again.", comment: "Footer of a lost insulin entry"))) {
                row(NSLocalizedString("Amount", comment: "Label of the lost insulin amount"), LostInsulinEntry.formatted(entry.units))
                row(NSLocalizedString("Leaking since", comment: "Label of the time from which insulin was lost"), entry.date.formatted(date: .abbreviated, time: .shortened))
                row(NSLocalizedString("Booked", comment: "Label of the time lost insulin was booked"), entry.bookedDate.formatted(date: .abbreviated, time: .shortened))
                row(NSLocalizedString("Booked by", comment: "Label of who booked lost insulin"), entry.isAutomatic
                    ? NSLocalizedString("Automatic booking", comment: "Lost insulin booked automatically")
                    : NSLocalizedString("You", comment: "Lost insulin booked by the user"))
            }

            LostInsulinTakenOffSection(halfHours: LostInsulinEntry.halfHours(of: entry.portions))

            Section {
                Button(role: .destructive) {
                    isConfirmingDelete = true
                } label: {
                    Text(NSLocalizedString("Delete Lost Insulin", comment: "Button that deletes a lost insulin entry"))
                        .frame(maxWidth: .infinity)
                }
            }
        }
        .insetGroupedListStyle()
        .navigationTitle(NSLocalizedString("Lost Insulin", comment: "Header of the lost insulin section"))
        .confirmationDialog(
            NSLocalizedString("Delete Lost Insulin?", comment: "Title of the confirmation to delete a lost insulin entry"),
            isPresented: $isConfirmingDelete,
            titleVisibility: .visible
        ) {
            Button(NSLocalizedString("Delete", comment: "Button that confirms deleting a lost insulin entry"), role: .destructive) {
                Task {
                    await onDelete(entry)
                    dismiss()
                }
            }
        }
    }

    private func row(_ title: String, _ value: String) -> some View {
        HStack {
            Text(title)
            Spacer()
            Text(value)
                .foregroundColor(.secondary)
        }
    }
}

/// When the lost insulin was delivered and how much of it, per half hour. It is taken off there: an entry subtracts
/// each part at its own delivery time, not at the time the leak began.
private struct LostInsulinTakenOffSection: View {
    let halfHours: [LostInsulinEntry.HalfHour]

    private static let intervalFormatter: DateIntervalFormatter = {
        let formatter = DateIntervalFormatter()
        formatter.dateStyle = .none
        formatter.timeStyle = .short
        return formatter
    }()

    var body: some View {
        Section(header: Text(NSLocalizedString("Taken Off Delivered Insulin", comment: "Header of the list of half hours that lost insulin is taken off"))) {
            ForEach(halfHours, id: \.self) { halfHour in
                HStack {
                    Text(Self.intervalFormatter.string(from: halfHour.interval) ?? "")
                    Spacer()
                    Text(LostInsulinEntry.formatted(halfHour.units))
                        .foregroundColor(.secondary)
                }
            }
        }
    }
}

/// Shared so edits survive SwiftUI re-creating the settings screen; every change is saved immediately.
final class LostInsulinSettingsStore: ObservableObject {
    static let shared = LostInsulinSettingsStore()

    @Published var settings = UserDefaults.standard.lostInsulinSettings {
        didSet {
            UserDefaults.standard.lostInsulinSettings = settings
        }
    }
}

private extension InsulinEffectLevel {
    /// The warning level's name alone, for a picker.
    var shortTitle: String {
        self >= .attention
            ? NSLocalizedString("Attention", comment: "Name of the highest insulin effect warning level")
            : NSLocalizedString("Watch", comment: "Name of the first insulin effect warning level")
    }
}

/// The lost insulin sections of the insulin effect settings.
struct LostInsulinSettingsSections: View {
    @EnvironmentObject private var displayGlucosePreference: DisplayGlucosePreference
    @ObservedObject private var store = LostInsulinSettingsStore.shared

    /// With more active carbs no lost insulin is estimated
    private var maximumCarbs: String {
        QuantityFormatter(for: .gram).string(from: InsulinEffectMonitor.maximumCarbsOnBoard) ?? ""
    }

    @ViewBuilder
    var body: some View {
        Section(
            header: Text(NSLocalizedString("Lost Insulin", comment: "Header of the lost insulin section")),
            footer: Text(String(
                format: NSLocalizedString("From a warning level on, and with at most %1$@ of active carbs, the monitor estimates how much insulin was lost. Once booked, it is taken out of active insulin and Loop doses for it. The notification opens the insulin effect screen, where you can book it. With automatic booking on, it is sent only when a limit kept Loop from booking.", comment: "Footer of the lost insulin notification switch (1: amount of carbs)"),
                maximumCarbs
            ))
        ) {
            Toggle(NSLocalizedString("Notify When Insulin Seems Lost", comment: "Switch for the lost insulin notification"), isOn: $store.settings.notificationsEnabled)
            Picker(NSLocalizedString("Notify from", comment: "Label of the level from which lost insulin is notified"), selection: $store.settings.notificationLevel) {
                ForEach([InsulinEffectLevel.watch, .attention], id: \.self) { level in
                    Text(level.shortTitle).tag(level)
                }
            }
            .disabled(!store.settings.notificationsEnabled)
        }

        Section(footer: Text(NSLocalizedString("Loop books the estimate on its own only at \"Attention\" and while a correction is visibly not working: glucose has fallen by at most a third of what the insulin of the last hour should have done. On top of that, at or above the glucose threshold and within these limits; manual bookings count against them, and so do automatic bookings you deleted. The higher dose follows at the next pod communication. A false alarm (carbs not entered, stress, illness, sensor error) leads to extra insulin.", comment: "Footer of the automatic lost insulin booking settings"))) {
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
    }

    /// `options` and `label` are in `unit`.
    private func picker(_ title: String, _ keyPath: WritableKeyPath<LostInsulinSettings, LoopQuantity>, unit: LoopUnit, options: [Double], label: @escaping (Double) -> String) -> some View {
        let selection = Binding<Double>(
            get: {
                let current = store.settings[keyPath: keyPath].doubleValue(for: unit)
                return options.min { abs($0 - current) < abs($1 - current) } ?? current
            },
            set: { store.settings[keyPath: keyPath] = LoopQuantity(unit: unit, doubleValue: $0) }
        )
        return ExpandableWheelPicker(title: Text(title), selection: selection, options: options, label: label)
    }
}
