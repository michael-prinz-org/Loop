//
//  LostInsulinViews.swift
//  Loop
//
//  Booking lost insulin, and one booked entry with its delete button.
//

import SwiftUI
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

    /// The bolus screen's formatter, so the amount is typed and shown the same way.
    private static let amountFormatter: NumberFormatter = {
        let formatter = QuantityFormatter(for: .internationalUnit)
        formatter.numberFormatter.roundingMode = .down
        return formatter.numberFormatter
    }()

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
        enteredAmount > (maximumAmount ?? 0)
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
                        if newValue.count > 5 {
                            enteredString = String(newValue.prefix(5))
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
