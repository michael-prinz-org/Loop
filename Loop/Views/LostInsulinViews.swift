//
//  LostInsulinViews.swift
//  Loop
//
//  Booking lost insulin, and one booked entry with its delete button.
//

import SwiftUI
import LoopKit
import LoopKitUI

/// Amount and time of lost insulin, prefilled with the monitor's estimate when there is one.
struct LostInsulinBookingView: View {
    @Environment(\.dismiss) private var dismiss

    /// How far back the loss can be dated
    static let maximumAge: TimeInterval = .hours(6)

    let now: Date
    /// The most insulin that can be booked as lost at a date
    let maximumUnits: (Date) -> LoopQuantity
    let onBook: (LoopQuantity, Date) -> Void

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

    init(estimate: LostInsulinEstimate?, now: Date, maximumUnits: @escaping (Date) -> LoopQuantity, onBook: @escaping (LoopQuantity, Date) -> Void) {
        self.now = now
        self.maximumUnits = maximumUnits
        self.onBook = onBook
        let estimated = estimate?.units.doubleValue(for: .internationalUnit)
        _enteredString = State(initialValue: estimated.flatMap { Self.amountFormatter.string(from: $0) } ?? "")
        _date = State(initialValue: estimate?.date ?? now)
    }

    private var enteredAmount: Double {
        Self.amountFormatter.number(from: enteredString)?.doubleValue ?? 0
    }

    private var maximumAmount: Double {
        maximumUnits(date).doubleValue(for: .internationalUnit)
    }

    private var isMoreThanPossible: Bool {
        enteredAmount > maximumAmount
    }

    private func units(_ amount: Double) -> LoopQuantity {
        LoopQuantity(unit: .internationalUnit, doubleValue: amount)
    }

    var body: some View {
        NavigationView {
            List {
                Section(footer: Text(String(
                    format: NSLocalizedString("At most %1$@: never more than the insulin still active, what was delivered from 3 hours before then until now, or the maximum bolus. After booking, the bolus screen opens with Loop's recommendation, which then includes the lost insulin.", comment: "Footer of the lost insulin booking screen (1: largest amount that can be booked)"),
                    LostInsulinEntry.formatted(units(maximumAmount))
                ))) {
                    amountRow
                    DatePicker(
                        NSLocalizedString("Lost at", comment: "Label of the time the insulin was lost"),
                        selection: $date,
                        in: now.addingTimeInterval(-Self.maximumAge)...now,
                        displayedComponents: .hourAndMinute
                    )
                    if isMoreThanPossible {
                        Text(String(
                            format: NSLocalizedString("More than the %1$@ that can have been lost then.", comment: "Warning on the lost insulin booking screen (1: largest amount that can be booked)"),
                            LostInsulinEntry.formatted(units(maximumAmount))
                        ))
                        .font(.callout)
                        .foregroundColor(.critical)
                    }
                }

                Section {
                    Button(NSLocalizedString("Book and Open Bolus", comment: "Button that books lost insulin and opens the bolus screen")) {
                        amountFocused = false
                        onBook(units(enteredAmount), date)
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
                row(NSLocalizedString("Lost at", comment: "Label of the time the insulin was lost"), entry.date.formatted(date: .abbreviated, time: .shortened))
                row(NSLocalizedString("Booked", comment: "Label of the time lost insulin was booked"), entry.bookedDate.formatted(date: .abbreviated, time: .shortened))
                row(NSLocalizedString("Booked by", comment: "Label of who booked lost insulin"), entry.isAutomatic
                    ? NSLocalizedString("Automatic booking", comment: "Lost insulin booked automatically")
                    : NSLocalizedString("You", comment: "Lost insulin booked by the user"))
            }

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
