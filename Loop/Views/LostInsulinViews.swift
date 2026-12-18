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

    /// In hundredths of a unit, so the options compare exactly
    @State private var hundredths: Int
    @State private var date: Date

    private static let step = 5

    init(estimate: LostInsulinEstimate?, now: Date, maximumUnits: @escaping (Date) -> LoopQuantity, onBook: @escaping (LoopQuantity, Date) -> Void) {
        self.now = now
        self.maximumUnits = maximumUnits
        self.onBook = onBook
        _hundredths = State(initialValue: estimate.map { Int(($0.units.doubleValue(for: .internationalUnit) * 100).rounded()) } ?? 0)
        _date = State(initialValue: estimate?.date ?? now)
    }

    private var maximumHundredths: Int {
        let maximum = Int((maximumUnits(date).doubleValue(for: .internationalUnit) * 100).rounded(.down))
        return maximum / Self.step * Self.step
    }

    private var options: [Int] {
        guard maximumHundredths >= Self.step else { return [0] }
        return [0] + Array(stride(from: Self.step, through: maximumHundredths, by: Self.step))
    }

    private func units(_ hundredths: Int) -> LoopQuantity {
        LoopQuantity(unit: .internationalUnit, doubleValue: Double(hundredths) / 100)
    }

    var body: some View {
        NavigationView {
            List {
                Section(footer: Text(String(
                    format: NSLocalizedString("At most %1$@: never more than the insulin still active, what was delivered from 3 hours before then until now, or the maximum bolus. After booking, the bolus screen opens with Loop's recommendation, which then includes the lost insulin.", comment: "Footer of the lost insulin booking screen (1: largest amount that can be booked)"),
                    LostInsulinEntry.formatted(units(maximumHundredths))
                ))) {
                    ExpandableWheelPicker(
                        title: Text(NSLocalizedString("Amount", comment: "Label of the lost insulin amount")),
                        selection: $hundredths,
                        options: options,
                        label: { LostInsulinEntry.formatted(units($0)) }
                    )
                    DatePicker(
                        NSLocalizedString("Lost at", comment: "Label of the time the insulin was lost"),
                        selection: $date,
                        in: now.addingTimeInterval(-Self.maximumAge)...now,
                        displayedComponents: .hourAndMinute
                    )
                }

                Section {
                    Button(NSLocalizedString("Book and Open Bolus", comment: "Button that books lost insulin and opens the bolus screen")) {
                        onBook(units(hundredths), date)
                    }
                    .disabled(hundredths <= 0)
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
            }
            .onChange(of: date) { _ in
                hundredths = min(hundredths, maximumHundredths)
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
