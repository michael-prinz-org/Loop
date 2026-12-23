//
//  LostInsulin.swift
//  Loop
//
//  Insulin that the pod delivered but that never arrived, e.g. through a leaking cannula. The user
//  books it, or Loop books it automatically from the insulin effect monitor's estimate. Lost insulin
//  never acted, so each entry is subtracted as negative boluses at the times the insulin was
//  *delivered*: the negative then cancels the pump's own dose exactly, insulin on board and insulin
//  effects leave the lost units out, and Loop doses for them like for any other missing insulin
//  (ADR 0002). Booking never contacts the pod (ADR 0001).
//

import Foundation
import HealthKit
import LoopAlgorithm
import LoopCore
import LoopKit

/// Insulin the pod delivered that never arrived.
struct LostInsulinEntry: Hashable, Identifiable {
    /// A part of the amount, at the time that part was delivered: a bolus, or one slice of a lasting dose.
    ///
    /// `units` is a plain number of U, not a `LoopQuantity`: the estimator's arithmetic (spread, deduction, share)
    /// is all in U, and the stored format is a plain number. Totals are handed on as quantities
    /// (`LostInsulinEntry.units`, `LostInsulinEstimate.units`).
    struct Portion: Hashable, Codable {
        /// When the pod delivered it
        var date: Date
        /// In U, positive
        var units: Double
    }

    let id: UUID
    /// When the leak is taken to have started: the start of the unexplained rise, or the time the user chose.
    /// Only the portions below decide what is subtracted and when.
    var date: Date
    /// The amount, split over the doses that delivered it, youngest first.
    var portions: [Portion]
    /// The pump's insulin at booking, for the insulin model the entry is subtracted with
    var insulinType: InsulinType?
    var isAutomatic: Bool
    var bookedDate: Date

    var units: LoopQuantity {
        LoopQuantity(unit: .internationalUnit, doubleValue: portions.totalUnits)
    }
}

extension Collection where Element == LostInsulinEntry.Portion {
    /// In U
    var totalUnits: Double {
        reduce(0) { $0 + $1.units }
    }
}

/// Units are stored as plain numbers of U. Entries written before the portions existed carry a single
/// amount at `date`; they decode as one portion there, which is how they were subtracted.
extension LostInsulinEntry: Codable {
    private enum CodingKeys: String, CodingKey {
        case id, date, units, portions, insulinType, isAutomatic, bookedDate
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let date = try container.decode(Date.self, forKey: .date)
        let portions: [Portion]
        if let stored = try container.decodeIfPresent([Portion].self, forKey: .portions) {
            portions = stored
        } else {
            portions = [Portion(date: date, units: try container.decode(Double.self, forKey: .units))]
        }
        self.init(
            id: try container.decode(UUID.self, forKey: .id),
            date: date,
            portions: portions,
            insulinType: try container.decodeIfPresent(InsulinType.self, forKey: .insulinType),
            isAutomatic: try container.decode(Bool.self, forKey: .isAutomatic),
            bookedDate: try container.decode(Date.self, forKey: .bookedDate)
        )
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(id, forKey: .id)
        try container.encode(date, forKey: .date)
        try container.encode(portions, forKey: .portions)
        // For a version that does not know portions yet
        try container.encode(units.doubleValue(for: .internationalUnit), forKey: .units)
        try container.encodeIfPresent(insulinType, forKey: .insulinType)
        try container.encode(isAutomatic, forKey: .isAutomatic)
        try container.encode(bookedDate, forKey: .bookedDate)
    }
}

extension LostInsulinEntry {
    static let syncIdentifierPrefix = "lost-insulin-"

    /// One negative bolus per portion, at the time that portion was delivered. Subtracted from the delivered
    /// doses, they cancel the lost insulin where it was given, so insulin on board never falls below what the
    /// remaining doses hold.
    var doseEntries: [DoseEntry] {
        portions.enumerated().map { index, portion in
            let volume = -portion.units
            return DoseEntry(
                type: .bolus,
                startDate: portion.date,
                endDate: portion.date,
                value: volume,
                unit: .units,
                deliveredUnits: volume,
                syncIdentifier: "\(Self.syncIdentifierPrefix)\(id.uuidString)-\(index)",
                insulinType: insulinType,
                automatic: false,
                manuallyEntered: true
            )
        }
    }

    /// Amounts are shown, typed in and read with at most this many decimals.
    static let maximumFractionDigits = 2

    /// Rounds to the nearest: an estimate is a sum of portions, so 1.15 U can arrive a rounding error below 1.15,
    /// and rounding down would show less than what is meant.
    static func amountFormatter(locale: Locale = .current) -> NumberFormatter {
        let formatter = NumberFormatter()
        formatter.locale = locale
        formatter.numberStyle = .decimal
        formatter.minimumFractionDigits = 0
        formatter.maximumFractionDigits = maximumFractionDigits
        formatter.roundingMode = .halfEven
        return formatter
    }

    /// `text`, being typed in, cut off after `maximumFractionDigits` decimals.
    static func limitingDecimals(of text: String, decimalSeparator: String) -> String {
        guard let separator = text.range(of: decimalSeparator) else { return text }
        return String(text[..<separator.upperBound] + text[separator.upperBound...].prefix(maximumFractionDigits))
    }

    /// "0.85 U"
    static func formatted(_ units: LoopQuantity) -> String {
        let formatter = amountFormatter()
        let number = formatter.string(from: NSNumber(value: units.doubleValue(for: .internationalUnit))) ?? ""
        return String(format: NSLocalizedString("%@ U", comment: "An amount of insulin (1: number of units)"), number)
    }

    /// The lost insulin of one half hour on the clock. The screens list these rather than the portions: an entry
    /// spread over every candidate slice can have dozens of portions, most of them a hundredth of a unit.
    struct HalfHour: Hashable {
        var interval: DateInterval
        var units: LoopQuantity
    }

    /// `portions` summed per half hour on the clock (:00 and :30 in `timeZone`), youngest first.
    static func halfHours(of portions: [Portion], timeZone: TimeZone = .current) -> [HalfHour] {
        let halfHour: TimeInterval = .minutes(30)
        var units: [Date: Double] = [:]
        for portion in portions {
            units[halfHourStart(of: portion.date, timeZone: timeZone), default: 0] += portion.units
        }
        return units
            .sorted { $0.key > $1.key }
            .map { start, sum in
                HalfHour(interval: DateInterval(start: start, duration: halfHour), units: LoopQuantity(unit: .internationalUnit, doubleValue: sum))
            }
    }

    /// The start of the half hour on the clock (:00 or :30 in `timeZone`) that `date` falls in.
    private static func halfHourStart(of date: Date, timeZone: TimeZone) -> Date {
        let halfHour: TimeInterval = .minutes(30)
        let offset = TimeInterval(timeZone.secondsFromGMT(for: date))
        let localTime = date.timeIntervalSince1970 + offset
        return Date(timeIntervalSince1970: (localTime / halfHour).rounded(.down) * halfHour - offset)
    }

    /// What the insulin delivery chart draws, oldest first: one negative bolus with the whole amount where the leak
    /// began, instead of one per portion. Entries whose leaks began in the same half hour on the clock are added up,
    /// at the earliest of them. Only those from `start` on.
    ///
    /// For drawing only. Insulin on board and insulin effects need the portions at their delivery times (`doseEntries`).
    static func chartDoses(of entries: [LostInsulinEntry], from start: Date, timeZone: TimeZone = .current) -> [DoseEntry] {
        Dictionary(grouping: entries) { halfHourStart(of: $0.date, timeZone: timeZone) }
            .values
            .compactMap { group -> DoseEntry? in
                guard let first = group.min(by: { $0.date < $1.date }), first.date >= start else { return nil }
                let volume = -group.reduce(0.0) { $0 + $1.portions.totalUnits }
                return DoseEntry(
                    type: .bolus,
                    startDate: first.date,
                    endDate: first.date,
                    value: volume,
                    unit: .units,
                    deliveredUnits: volume,
                    syncIdentifier: "\(syncIdentifierPrefix)chart-\(first.id.uuidString)",
                    insulinType: first.insulinType,
                    automatic: false,
                    manuallyEntered: true
                )
            }
            .sorted { $0.startDate < $1.startDate }
    }
}

extension DoseEntry {
    /// Lost insulin is the only negative bolus.
    var isLostInsulin: Bool { type == .bolus && volume < 0 }
}

extension SimpleInsulinDose {
    /// Lost insulin is the only negative bolus.
    var isLostInsulin: Bool { deliveryType == .bolus && volume < 0 }
}

/// An automatic booking the user deleted. It subtracts nothing any more, but still counts against the automatic
/// booking's limits: deleting it says it was a false alarm, so Loop must not book the same again at once.
struct DeletedLostInsulinBooking: Codable, Equatable {
    /// In U, positive
    var units: Double
    var bookedDate: Date
    var deletedDate: Date
}

/// The booked entries, in UserDefaults. Safe to read from any thread.
final class LostInsulinStore: @unchecked Sendable {
    static let shared = LostInsulinStore()

    /// Kept for the insulin statistics; older entries are dropped when one is added.
    static let retention: TimeInterval = .days(100)
    /// Longer than any period the automatic booking's limits can cover
    static let deletedBookingRetention: TimeInterval = .days(1)

    private let defaults: UserDefaults
    private let lock = UnfairLock()
    /// Sorted by `date`
    private var cached: [LostInsulinEntry]
    private var cachedDeletedBookings: [DeletedLostInsulinBooking]

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        self.cachedDeletedBookings = defaults.deletedLostInsulinBookings
        self.cached = defaults.lostInsulinEntries.sorted { $0.date < $1.date }
    }

    var entries: [LostInsulinEntry] {
        lock.withLock { cached }
    }

    /// Automatic bookings deleted within `deletedBookingRetention` of the latest deletion
    var deletedBookings: [DeletedLostInsulinBooking] {
        lock.withLock { cachedDeletedBookings }
    }

    /// Entries whose leak falls from `start` to `end` (to the latest when nil), sorted by date.
    func entries(from start: Date, to end: Date? = nil) -> [LostInsulinEntry] {
        entries.filter { entry in
            entry.date >= start && (end.map { entry.date <= $0 } ?? true)
        }
    }

    /// The negative boluses of every entry that fall in the range, oldest first. An entry's portions sit at the
    /// delivery times, which can lie well before its leak time, so they are selected by their own dates.
    func doseEntries(from start: Date, to end: Date? = nil) -> [DoseEntry] {
        entries
            .flatMap(\.doseEntries)
            .filter { dose in dose.startDate >= start && (end.map { dose.startDate <= $0 } ?? true) }
            .sorted { $0.startDate < $1.startDate }
    }

    func add(_ entry: LostInsulinEntry, now: Date) {
        lock.withLock {
            cached = (cached.filter { $0.date >= now.addingTimeInterval(-Self.retention) } + [entry]).sorted { $0.date < $1.date }
            defaults.lostInsulinEntries = cached
        }
    }

    /// An automatic booking stays on record in `deletedBookings`. A manual one does not: deleting it corrects an
    /// entry of the user's own.
    func delete(id: UUID, now: Date) {
        lock.withLock {
            let deleted = cached.filter { $0.id == id && $0.isAutomatic }.map {
                DeletedLostInsulinBooking(units: $0.portions.totalUnits, bookedDate: $0.bookedDate, deletedDate: now)
            }
            cached.removeAll { $0.id == id }
            defaults.lostInsulinEntries = cached
            if !deleted.isEmpty {
                let oldest = now.addingTimeInterval(-Self.deletedBookingRetention)
                cachedDeletedBookings = cachedDeletedBookings.filter { $0.deletedDate >= oldest } + deleted
                defaults.deletedLostInsulinBookings = cachedDeletedBookings
            }
        }
    }
}

/// The pump's dose records plus lost insulin as negative boluses: the insulin that acted. Whatever computes
/// insulin on board or insulin effects reads doses through this. The insulin delivery log, Apple Health and
/// remote uploads keep the pump's records.
final class LostInsulinAdjustedDoseStore: DoseStoreProtocol {
    let base: DoseStoreProtocol
    let lostInsulin: LostInsulinStore

    init(base: DoseStoreProtocol, lostInsulin: LostInsulinStore) {
        self.base = base
        self.lostInsulin = lostInsulin
    }

    /// In chronological order by startDate, as DoseStore returns them.
    func getNormalizedDoseEntries(start: Date, end: Date?) async throws -> [DoseEntry] {
        let doses = try await base.getNormalizedDoseEntries(start: start, end: end)
        return Self.merged(doses, lostInsulin.doseEntries(from: start, to: end))
    }

    /// Keeps the order of `doses`, each lost entry after the doses that start no later than it.
    static func merged(_ doses: [DoseEntry], _ lost: [DoseEntry]) -> [DoseEntry] {
        guard !lost.isEmpty else { return doses }
        var result: [DoseEntry] = []
        result.reserveCapacity(doses.count + lost.count)
        var lostIndex = lost.startIndex
        for dose in doses {
            while lostIndex < lost.endIndex, lost[lostIndex].startDate < dose.startDate {
                result.append(lost[lostIndex])
                lostIndex += 1
            }
            result.append(dose)
        }
        result.append(contentsOf: lost[lostIndex...])
        return result
    }

    func addDoses(_ doses: [DoseEntry], from device: HKDevice?) async throws {
        try await base.addDoses(doses, from: device)
    }

    var lastReservoirValue: ReservoirValue? { base.lastReservoirValue }

    var lastAddedPumpData: Date { base.lastAddedPumpData }
}

/// The insulin effect monitor's two readings of a loop cycle, and the estimate of the insulin lost. The readings
/// differ only while lost insulin is booked.
///
/// Booked lost insulin leaves insulin on board and insulin effects, so a monitor that read the corrected doses would
/// calm down with every booking, although the pod may still be leaking. What is shown therefore comes from the pump's
/// records alone. The estimate and the automatic booking need the corrected doses instead, or they would find the
/// loss that is already booked all over again.
struct InsulinEffectAssessments: Equatable {
    /// From the pump's records, as if nothing had been booked: the level on the screens and the watch
    private(set) var shown = InsulinEffectAssessment.unknown(at: .distantPast)
    /// With booked lost insulin deducted: what the estimate, its notification and the automatic booking go by
    private(set) var corrected = InsulinEffectAssessment.unknown(at: .distantPast)
    /// Only while both readings show a warning level
    private(set) var estimate: LostInsulinEstimate?

    /// Takes over the evaluations of a loop cycle, each held back by its own previous one.
    ///
    /// An estimate goes with the levels as they are shown, not with this evaluation's signals: while a level is still
    /// held back, an estimate would invite dosing for a rise the monitor has not confirmed.
    ///
    /// - Parameter makeEstimate: Called with `corrected`, and only when an estimate can be shown
    mutating func update(
        asDelivered: InsulinEffectAssessment,
        corrected newCorrected: InsulinEffectAssessment,
        makeEstimate: (InsulinEffectAssessment) -> LostInsulinEstimate?
    ) {
        shown = InsulinEffectMonitor.persisting(asDelivered, after: shown)
        corrected = InsulinEffectMonitor.persisting(newCorrected, after: corrected)
        estimate = shown.level.isWarning && corrected.level.isWarning ? makeEstimate(corrected) : nil
    }

    /// After lost insulin was booked or deleted: the estimate no longer fits the doses. The levels stay.
    mutating func dropEstimate() {
        estimate = nil
    }
}

/// Insulin delivered, lost insulin negative
struct LostInsulinDelivery {
    let start: Date
    let end: Date
    let units: LoopQuantity
}

/// How much insulin was probably lost, when the leak began, and which doses it is taken from.
struct LostInsulinEstimate: Equatable {
    /// The start of the unexplained rise
    var date: Date
    /// Split over the doses that delivered it, youngest first
    var portions: [LostInsulinEntry.Portion]

    var units: LoopQuantity {
        LoopQuantity(unit: .internationalUnit, doubleValue: portions.totalUnits)
    }
}

/// Estimates lost insulin from the rise that neither insulin nor the entered carbs explain.
///
/// The rise beyond what the carbs explain, divided by the insulin sensitivity, is the insulin effect that is
/// missing so far. That effect is then matched against the insulin actually delivered: each candidate dose would
/// by now have shown the share `1 − IOB%` of its effect, counted from the moment it was delivered.
///
/// A leaking cannula does not swallow whole doses and spare others — it loses the same share of everything that
/// runs through it. So there is one unknown, that share: the missing effect divided by the effect the whole
/// candidate pool would have shown by now. The share times what the pool delivered is the amount lost, and it is
/// taken off every candidate in proportion to what that candidate delivered.
///
/// Insulin that has not yet shown `minimumShownShare` of its effect is no candidate: nothing has been observed
/// about it either way, and it would raise the amount — more units in the pool, barely any more shown effect —
/// only to have part of that amount cancel the correction that was just given.
/// If even losing all of the candidates would not show the missing effect, there is no estimate at all: insulin
/// that was never delivered cannot be the explanation for the rise.
enum LostInsulinEstimator {
    /// How far before the rise a dose may have been delivered and still count as possibly lost.
    static let deliveryWindow: TimeInterval = .hours(3)
    /// A dose that lasts is split into slices this long, each counted at its start. Dating a slice at its start
    /// rather than its middle subtracts slightly less insulin than was delivered, which is the safe direction.
    static let sliceDuration: TimeInterval = .minutes(5)
    /// Smaller estimates are not offered.
    static let minimumUnits = LoopQuantity(unit: .internationalUnit, doubleValue: 0.1)
    /// Estimates are rounded down to this step, in U.
    static let increment = 0.05
    /// A dose must have shown at least this share of its effect before it counts as possibly lost. Younger insulin
    /// has had no time to show anything, so nothing has been observed that says it went missing — and booking it
    /// would cancel a correction that was just given, which Loop would then recommend a second time. For the
    /// rapid-acting adult model this holds back roughly the last 25 minutes of delivery.
    static let minimumShownShare = 0.05
    /// How far apart two delivery times may be and still count as the same one. A booked entry's portion times go
    /// through storage and back, so they return as the same instant but not necessarily to the last bit.
    static let timeTolerance: TimeInterval = 1
    /// Floating-point noise. An amount in U at or below it counts as nothing, and a share or a rounding step within
    /// it of a bound counts as on that bound.
    static let negligible = 1e-9

    /// What an estimate needs from a loop cycle, over the monitor's lookback window.
    struct Input {
        var now: Date
        /// The date of the latest sensor reading
        var latestReading: Date
        var counteraction: [InsulinEffectMonitorInput.Rate]
        /// What the entered carbs explain, interval by interval, from Loop's own dynamic absorption
        var carbEffects: [InsulinEffectMonitorInput.Rate]
        var insulinSensitivity: LoopQuantity
        var insulinModel: LoopAlgorithm.InsulinModel
        var deliveries: [LostInsulinDelivery]
        var maxBolus: LoopQuantity
    }

    /// The estimate under `assessment`, which must have booked lost insulin deducted.
    ///
    /// From the first warning level on, but never with more than the monitor's `maximumCarbsOnBoard` active: a rise
    /// during a meal has a likelier explanation than a leak, and dynamic absorption is least reliable while carbs are
    /// still absorbing. The carb limit is its own condition here, not a by-product of the level.
    static func estimate(from input: Input, assessment: InsulinEffectAssessment) -> LostInsulinEstimate? {
        guard assessment.level.isWarning,
              hasFewCarbsOnBoard(assessment),
              let activeInsulin = assessment.insulinOnBoard else {
            return nil
        }
        return estimate(
            counteraction: input.counteraction,
            carbEffects: input.carbEffects,
            latest: input.latestReading,
            insulinSensitivity: input.insulinSensitivity,
            insulinModel: input.insulinModel,
            deliveries: input.deliveries,
            activeInsulin: activeInsulin,
            maxBolus: input.maxBolus,
            now: input.now
        )
    }

    static func hasFewCarbsOnBoard(_ assessment: InsulinEffectAssessment) -> Bool {
        let carbsOnBoard = assessment.carbsOnBoard?.doubleValue(for: .gram) ?? 0
        return carbsOnBoard <= InsulinEffectMonitor.maximumCarbsOnBoard.doubleValue(for: .gram)
    }

    /// - Parameters:
    ///   - counteraction: The insulin counteraction of the lookback window.
    ///   - carbEffects: What the entered carbs explain over the same window.
    ///   - latest: The date of the latest sensor reading.
    ///   - deliveries: The doses of the delivery window and later, lost insulin negative.
    ///   - activeInsulin: The insulin on board, lost insulin already booked deducted. A cap for every estimate.
    ///   - maxBolus: The maximum bolus, a cap for every estimate.
    static func estimate(
        counteraction: [InsulinEffectMonitorInput.Rate],
        carbEffects: [InsulinEffectMonitorInput.Rate],
        latest: Date,
        insulinSensitivity: LoopQuantity,
        insulinModel: LoopAlgorithm.InsulinModel,
        deliveries: [LostInsulinDelivery],
        activeInsulin: LoopQuantity,
        maxBolus: LoopQuantity,
        now: Date
    ) -> LostInsulinEstimate? {
        let sensitivity = insulinSensitivity.doubleValue(for: .milligramsPerDeciliterPerInternationalUnit)
        guard sensitivity > 0 else { return nil }

        // The unexplained rise: from the latest rate back while each one exceeds what the carbs explain
        let rates = counteraction.filter { $0.end <= latest }.sorted { $0.end < $1.end }
        guard let last = rates.last, latest.timeIntervalSince(last.end) <= .minutes(10) else { return nil }
        var excess: Double = 0
        var riseStart: Date?
        for rate in rates.reversed() {
            let explained = explainedRate(at: rate, carbEffects: carbEffects)
            let rateExcess = rate.rate.doubleValue(for: .milligramsPerDeciliterPerMinute) - explained
            guard rateExcess > 0 else { break }
            excess += rateExcess * rate.end.timeIntervalSince(rate.start).minutes
            riseStart = rate.start
        }
        guard let riseStart, excess > 0 else { return nil }

        // The insulin effect that is missing so far, and the doses that could have carried it
        let missingEffect = excess / sensitivity
        let candidates = candidatePortions(lostFrom: riseStart, deliveries: deliveries, insulinModel: insulinModel, now: now)
        guard let lost = unitsLost(explaining: missingEffect, from: candidates, insulinModel: insulinModel, now: now) else {
            // Even losing all of the delivered insulin would not show this much, so a leak is not the explanation.
            return nil
        }

        let most = maximum(
            delivered: candidates.totalUnits,
            activeInsulin: activeInsulin.doubleValue(for: .internationalUnit),
            maxBolus: maxBolus.doubleValue(for: .internationalUnit)
        )
        guard let total = offered(lost, atMost: most) else { return nil }
        return LostInsulinEstimate(date: riseStart, portions: spread(total, over: candidates))
    }

    /// The most that can be booked as lost, in U, rounded down to `increment`: what the candidate doses delivered,
    /// at most the insulin still active — insulin that has already acted cannot be made up for now, whatever went
    /// missing earlier — and at most the maximum bolus. The estimate, the booking screen and every booking are held
    /// to it.
    static func maximum(delivered: Double, activeInsulin: Double, maxBolus: Double) -> Double {
        roundedDown(max(0, min(delivered, activeInsulin, maxBolus)))
    }

    /// `units` held to every limit and rounded down to `increment`, or nil when that leaves less than `minimumUnits`,
    /// which is not worth offering or booking on its own.
    static func offered(_ units: Double, atMost limits: Double...) -> Double? {
        let value = roundedDown(limits.reduce(units, min))
        guard value >= minimumUnits.doubleValue(for: .internationalUnit) - negligible else { return nil }
        return value
    }

    /// What the entered carbs explain over the interval of `rate`, in mg/dL/min.
    static func explainedRate(at rate: InsulinEffectMonitorInput.Rate, carbEffects: [InsulinEffectMonitorInput.Rate]) -> Double {
        let seconds = carbEffects.reduce(0.0) { $0 + overlap(of: $1, with: rate) }
        guard seconds > 0 else { return 0 }
        let effect = carbEffects.reduce(0.0) {
            $0 + $1.rate.doubleValue(for: .milligramsPerDeciliterPerMinute) * overlap(of: $1, with: rate) / 60
        }
        return effect * 60 / seconds
    }

    private static func overlap(of rate: InsulinEffectMonitorInput.Rate, with other: InsulinEffectMonitorInput.Rate) -> TimeInterval {
        max(0, min(rate.end, other.end).timeIntervalSince(max(rate.start, other.start)))
    }

    /// Down to `increment`; a value a rounding error below a step counts as the step.
    static func roundedDown(_ units: Double) -> Double {
        (units / increment + negligible).rounded(.down) * increment
    }

    /// The insulin that can have been lost at a leak starting at `date`: everything delivered from `deliveryWindow`
    /// before it until now that has shown at least `minimumShownShare` of its effect, in slices at their delivery
    /// times, youngest first, less what is already booked as lost.
    ///
    /// Insulin too young to have shown anything is left out entirely. It would add its units to what the pool
    /// delivered while adding almost nothing to what the pool has shown, so it raises the amount booked without
    /// any observation behind it — and part of that amount then cancels the very correction that was just given.
    ///
    /// Loss already booked is taken off the very insulin it was booked from, matched by delivery time: each
    /// negative bolus sits at the time of the portion it was booked for.
    static func candidatePortions(
        lostFrom date: Date,
        deliveries: [LostInsulinDelivery],
        insulinModel: LoopAlgorithm.InsulinModel,
        now: Date
    ) -> [LostInsulinEntry.Portion] {
        let windowStart = date.addingTimeInterval(-deliveryWindow)
        var delivered: [LostInsulinEntry.Portion] = []
        var booked: [LostInsulinEntry.Portion] = []
        for delivery in deliveries {
            if delivery.units.doubleValue(for: .internationalUnit) < 0 {
                let units = -delivery.units(from: windowStart, to: now).doubleValue(for: .internationalUnit)
                if units > negligible {
                    booked.append(LostInsulinEntry.Portion(date: delivery.start, units: units))
                }
            } else {
                delivered.append(contentsOf: delivery.slices(from: windowStart, to: now).filter { portion in
                    1 - insulinModel.percentEffectRemaining(at: now.timeIntervalSince(portion.date)) >= minimumShownShare
                })
            }
        }
        // Youngest first. Every candidate gives up the same share of itself, so the order decides nothing about
        // the amount; it is the order the portions are shown and stored in.
        delivered.sort { $0.date > $1.date }
        return subtractingBooked(booked, from: delivered)
    }

    /// `portions` less `booked`, each booked amount taken off the portion at its own delivery time.
    ///
    /// Matching by time, rather than taking the booked total off the youngest end, is what keeps a dose delivered
    /// *after* a booking from being deducted in place of the dose that was actually booked. A booked amount that
    /// finds no portion at its time — the window start can cut a lasting dose's first slice at a different point
    /// than it did when the booking was made — comes off the youngest portions instead
    /// (`droppingYoungest(_:from:)`), so what is left to lose is never overstated.
    static func subtractingBooked(_ booked: [LostInsulinEntry.Portion], from portions: [LostInsulinEntry.Portion]) -> [LostInsulinEntry.Portion] {
        guard !booked.isEmpty else { return portions }
        var remaining = booked
        var result: [LostInsulinEntry.Portion] = []
        for portion in portions {
            var units = portion.units
            for index in remaining.indices {
                guard units > negligible else { break }
                guard remaining[index].units > negligible,
                      abs(remaining[index].date.timeIntervalSince(portion.date)) <= timeTolerance else { continue }
                let taken = min(units, remaining[index].units)
                units -= taken
                remaining[index].units -= taken
            }
            if units > negligible {
                result.append(LostInsulinEntry.Portion(date: portion.date, units: units))
            }
        }
        return droppingYoungest(remaining.totalUnits, from: result)
    }

    /// `portions`, youngest first, without their youngest `units`: whole portions from the front, and the portion
    /// that straddles the cut split.
    static func droppingYoungest(_ units: Double, from portions: [LostInsulinEntry.Portion]) -> [LostInsulinEntry.Portion] {
        guard units > negligible else { return portions }
        var remaining = units
        var result: [LostInsulinEntry.Portion] = []
        for portion in portions {
            guard remaining > negligible else {
                result.append(portion)
                continue
            }
            let dropped = min(portion.units, remaining)
            remaining -= dropped
            if portion.units - dropped > negligible {
                result.append(LostInsulinEntry.Portion(date: portion.date, units: portion.units - dropped))
            }
        }
        return result
    }

    /// `units` split over `portions` in proportion to what each of them delivered, keeping their times.
    ///
    /// A leak loses the same share of everything that runs through it, so every candidate gives up the same
    /// fraction of itself rather than the youngest being emptied first. The fraction never exceeds 1, so no
    /// delivery time ever gives up more than it delivered and insulin on board cannot be driven below zero.
    static func spread(_ units: Double, over portions: [LostInsulinEntry.Portion]) -> [LostInsulinEntry.Portion] {
        let delivered = portions.totalUnits
        guard units > negligible, delivered > negligible else { return [] }
        let fraction = min(1, units / delivered)
        return portions.compactMap { portion in
            let lost = portion.units * fraction
            return lost > negligible ? LostInsulinEntry.Portion(date: portion.date, units: lost) : nil
        }
    }

    /// The units lost if every candidate lost the same share of itself, or nil when even losing all of them would
    /// not show `missingEffect`.
    ///
    /// One observation and one unknown, the share: `missingEffect` over the effect the whole pool would have shown
    /// by now. Dividing by the pool's total shown effect, rather than by one dose's share at a time, is what keeps
    /// a young dose — which has shown almost nothing — from driving the amount on its own.
    static func unitsLost(
        explaining missingEffect: Double,
        from candidates: [LostInsulinEntry.Portion],
        insulinModel: LoopAlgorithm.InsulinModel,
        now: Date
    ) -> Double? {
        let shown = candidates.reduce(0.0) { total, portion in
            total + portion.units * (1 - insulinModel.percentEffectRemaining(at: now.timeIntervalSince(portion.date)))
        }
        guard shown > 0 else { return nil }
        let share = missingEffect / shown
        guard share <= 1 + negligible else { return nil }
        return min(share, 1) * candidates.totalUnits
    }
}

extension LostInsulinEstimator.Input {
    /// From the loop cycle that `monitorInput` was made from, booked lost insulin deducted. Nil without a sensor
    /// reading or an insulin sensitivity.
    init?(monitorInput: InsulinEffectMonitorInput, input: StoredDataAlgorithmInput, output: AlgorithmOutput<StoredCarbEntry>) {
        guard let latest = monitorInput.readings.last, let sensitivity = monitorInput.insulinSensitivity else { return nil }
        let now = monitorInput.now
        let start = now.addingTimeInterval(-InsulinEffectMonitor.lookback)
        self.init(
            now: now,
            latestReading: latest.date,
            counteraction: monitorInput.counteraction,
            // `output.effects.carbs` only reaches back as far as retrospective correction needs, which is shorter than
            // the lookback, so the effect is recomputed from the same absorption status over the whole window.
            carbEffects: Self.rates(of: output.effects.carbStatus.dynamicGlucoseEffects(
                from: start,
                to: now,
                carbRatios: input.carbRatio,
                insulinSensitivitiesMgdlPerUnit: input.sensitivityMgdlPerUnit,
                absorptionModel: input.carbAbsorptionModel.model
            )),
            insulinSensitivity: sensitivity,
            insulinModel: input.recommendationInsulinModel,
            deliveries: LostInsulinDelivery.throughThePump(input.doses.filter { $0.endDate >= start.addingTimeInterval(-LostInsulinEstimator.deliveryWindow) }),
            maxBolus: LoopQuantity(unit: .internationalUnit, doubleValue: input.maxBolus)
        )
    }

    /// A cumulative glucose effect as the rate of each of its intervals.
    static func rates(of effects: [LoopAlgorithm.GlucoseEffect]) -> [InsulinEffectMonitorInput.Rate] {
        zip(effects, effects.dropFirst()).compactMap { previous, current in
            let minutes = current.startDate.timeIntervalSince(previous.startDate).minutes
            guard minutes > 0 else { return nil }
            let change = current.mgdl - previous.mgdl
            return InsulinEffectMonitorInput.Rate(
                start: previous.startDate,
                end: current.startDate,
                rate: LoopQuantity(unit: .milligramsPerDeciliterPerMinute, doubleValue: change / minutes)
            )
        }
    }
}

extension LostInsulinDelivery {
    /// A dose of the loop cycle's input; lost insulin is negative.
    init(_ dose: SimpleInsulinDose) {
        self.init(start: dose.startDate, end: dose.endDate, units: LoopQuantity(unit: .internationalUnit, doubleValue: dose.volume))
    }

    /// The doses a leak at the pod can concern: what the pump delivered, and lost insulin already booked (negative),
    /// so that it is deducted. Insulin entered by hand — a pen, inhaled insulin — never ran through the cannula, so
    /// it is never a candidate. It stays in insulin on board as usual.
    static func throughThePump(_ doses: [SimpleInsulinDose]) -> [Self] {
        doses
            .filter { !$0.manuallyEntered || $0.isLostInsulin }
            .map { Self($0) }
    }

    /// The part of `units` within the interval, in proportion to time. A dose with no duration counts only if it falls inside.
    func units(from start: Date, to end: Date) -> LoopQuantity {
        let total = units.doubleValue(for: .internationalUnit)
        let duration = self.end.timeIntervalSince(self.start)
        let part: Double
        if duration <= 0 {
            part = self.start >= start && self.start <= end ? total : 0
        } else {
            let overlap = min(end, self.end).timeIntervalSince(max(start, self.start))
            part = overlap > 0 ? total * overlap / duration : 0
        }
        return LoopQuantity(unit: .internationalUnit, doubleValue: part)
    }

    /// The part within the interval, cut into slices of `sliceDuration`, each dated at its start. The slices are
    /// anchored at the dose's own start, so windows that begin on a slice boundary or before the dose yield the same
    /// slices. A window that begins inside a slice cuts it short and dates the rest at the window's start, which is
    /// why booked loss that finds no portion at its time falls back to `droppingYoungest(_:from:)`.
    func slices(from start: Date, to end: Date) -> [LostInsulinEntry.Portion] {
        let total = units.doubleValue(for: .internationalUnit)
        let duration = self.end.timeIntervalSince(self.start)
        guard duration > 0 else {
            guard self.start >= start, self.start <= end, total > 0 else { return [] }
            return [LostInsulinEntry.Portion(date: self.start, units: total)]
        }
        let from = max(start, self.start)
        let to = min(end, self.end)
        guard to > from, total > 0 else { return [] }
        let rate = total / duration
        var slices: [LostInsulinEntry.Portion] = []
        var sliceStart = self.start
        while sliceStart < to {
            let sliceEnd = min(self.end, sliceStart.addingTimeInterval(LostInsulinEstimator.sliceDuration))
            let partStart = max(sliceStart, from)
            let partEnd = min(sliceEnd, to)
            if partEnd > partStart {
                slices.append(LostInsulinEntry.Portion(date: partStart, units: rate * partEnd.timeIntervalSince(partStart)))
            }
            sliceStart = sliceEnd
        }
        return slices
    }
}

/// When Loop books lost insulin on its own, and how much.
enum LostInsulinAutoBooking {
    /// The units of `estimate` to book now, or nil. Books only at "Attention", which has held for two evaluations,
    /// while a correction is visibly not working, at or above the glucose threshold, within the per-booking and
    /// per-period limits, and not sooner than the minimum interval after the last booking. Manual bookings count
    /// against the limits, and so do automatic ones the user `deleted`; for those the minimum interval starts at the
    /// deletion.
    ///
    /// - Parameter assessment: With booked lost insulin deducted (`InsulinEffectAssessments.corrected`)
    static func units(
        of estimate: LostInsulinEstimate,
        assessment: InsulinEffectAssessment,
        settings: LostInsulinSettings,
        booked: [LostInsulinEntry],
        deleted: [DeletedLostInsulinBooking],
        now: Date
    ) -> LoopQuantity? {
        guard settings.automaticBookingEnabled,
              assessment.level >= .attention,
              isCorrectionNotWorking(assessment),
              let glucose = assessment.glucose,
              glucose >= settings.automaticBookingMinimumGlucose else {
            return nil
        }
        if let lastChange = (booked.map(\.bookedDate) + deleted.map(\.deletedDate)).max(),
           now.timeIntervalSince(lastChange) < settings.automaticBookingMinimumInterval.doubleValue(for: .minute) * 60 {
            return nil
        }
        let periodStart = now.addingTimeInterval(-settings.automaticBookingPeriod.doubleValue(for: .minute) * 60)
        let bookedInPeriod = booked
            .filter { $0.bookedDate > periodStart }
            .reduce(0) { $0 + $1.units.doubleValue(for: .internationalUnit) }
        let deletedInPeriod = deleted
            .filter { $0.bookedDate > periodStart }
            .reduce(0) { $0 + $1.units }
        let remaining = settings.automaticBookingMaximumPerPeriod.doubleValue(for: .internationalUnit) - bookedInPeriod - deletedInPeriod
        return LostInsulinEstimator.offered(
            estimate.units.doubleValue(for: .internationalUnit),
            atMost: settings.automaticBookingMaximumPerBooking.doubleValue(for: .internationalUnit), remaining
        ).map { LoopQuantity(unit: .internationalUnit, doubleValue: $0) }
    }

    /// Whether glucose fell by at most a third of what the insulin of the last hour should have done. The most
    /// leak-specific sign there is: insulin is being given and glucose does not come down. The monitor's other signals
    /// also fit an under-bolused meal, where the insulin on board is real.
    ///
    /// The same test as the monitor's `correctionNotWorking` signal, less its fixed 180 mg/dL: the automatic booking
    /// has a glucose threshold of its own, which may be lower.
    static func isCorrectionNotWorking(_ assessment: InsulinEffectAssessment) -> Bool {
        guard let hourChange = assessment.hourChange?.doubleValue(for: .milligramsPerDeciliter),
              let expectedDrop = assessment.expectedHourDrop?.doubleValue(for: .milligramsPerDeciliter) else {
            return false
        }
        return expectedDrop >= InsulinEffectMonitor.minimumExpectedHourDrop.doubleValue(for: .milligramsPerDeciliter)
            && -hourChange <= expectedDrop / 3
            && LostInsulinEstimator.hasFewCarbsOnBoard(assessment)
    }
}
