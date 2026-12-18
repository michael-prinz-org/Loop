//
//  LostInsulin.swift
//  Loop
//
//  Insulin that the pod delivered but that never arrived, e.g. through a leaking cannula. The user
//  books it, or Loop books it automatically from the insulin effect monitor's estimate. Each entry
//  counts as a negative bolus at the time of the leak, so insulin on board and insulin effects leave
//  the lost units out and Loop doses for them like for any other missing insulin (ADR 0002).
//  Booking never contacts the pod (ADR 0001).
//

import Foundation
import HealthKit
import LoopAlgorithm
import LoopCore
import LoopKit

/// Insulin the pod delivered that never arrived.
struct LostInsulinEntry: Hashable, Identifiable {
    let id: UUID
    /// When the insulin was lost: the estimated start of the unexplained rise, or the time the user chose.
    var date: Date
    var units: LoopQuantity
    /// The pump's insulin at booking, for the insulin model the entry is subtracted with
    var insulinType: InsulinType?
    var isAutomatic: Bool
    var bookedDate: Date
}

/// Units are stored as a plain number of U.
extension LostInsulinEntry: Codable {
    private enum CodingKeys: String, CodingKey {
        case id, date, units, insulinType, isAutomatic, bookedDate
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.init(
            id: try container.decode(UUID.self, forKey: .id),
            date: try container.decode(Date.self, forKey: .date),
            units: LoopQuantity(unit: .internationalUnit, doubleValue: try container.decode(Double.self, forKey: .units)),
            insulinType: try container.decodeIfPresent(InsulinType.self, forKey: .insulinType),
            isAutomatic: try container.decode(Bool.self, forKey: .isAutomatic),
            bookedDate: try container.decode(Date.self, forKey: .bookedDate)
        )
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(id, forKey: .id)
        try container.encode(date, forKey: .date)
        try container.encode(units.doubleValue(for: .internationalUnit), forKey: .units)
        try container.encodeIfPresent(insulinType, forKey: .insulinType)
        try container.encode(isAutomatic, forKey: .isAutomatic)
        try container.encode(bookedDate, forKey: .bookedDate)
    }
}

extension LostInsulinEntry {
    static let syncIdentifierPrefix = "lost-insulin-"

    /// A negative bolus at `date`: subtracted from the delivered doses, it leaves the lost units out of
    /// insulin on board and insulin effects.
    var doseEntry: DoseEntry {
        let volume = -units.doubleValue(for: .internationalUnit)
        return DoseEntry(
            type: .bolus,
            startDate: date,
            endDate: date,
            value: volume,
            unit: .units,
            deliveredUnits: volume,
            syncIdentifier: Self.syncIdentifierPrefix + id.uuidString,
            insulinType: insulinType,
            automatic: false,
            manuallyEntered: true
        )
    }

    /// "0.85 U"
    static func formatted(_ units: LoopQuantity) -> String {
        let formatter = NumberFormatter()
        formatter.numberStyle = .decimal
        formatter.minimumFractionDigits = 0
        formatter.maximumFractionDigits = 2
        let number = formatter.string(from: NSNumber(value: units.doubleValue(for: .internationalUnit))) ?? ""
        return String(format: NSLocalizedString("%@ U", comment: "An amount of insulin (1: number of units)"), number)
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

/// The booked entries, in UserDefaults. Safe to read from any thread.
final class LostInsulinStore: @unchecked Sendable {
    static let shared = LostInsulinStore()

    /// Kept for the insulin statistics; older entries are dropped when one is added.
    static let retention: TimeInterval = .days(100)

    private let defaults: UserDefaults
    private let lock = UnfairLock()
    /// Sorted by `date`
    private var cached: [LostInsulinEntry]

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        self.cached = defaults.lostInsulinEntries.sorted { $0.date < $1.date }
    }

    var entries: [LostInsulinEntry] {
        lock.withLock { cached }
    }

    /// Entries lost from `start` to `end` (to the latest when nil), sorted by date.
    func entries(from start: Date, to end: Date? = nil) -> [LostInsulinEntry] {
        entries.filter { entry in
            entry.date >= start && (end.map { entry.date <= $0 } ?? true)
        }
    }

    func add(_ entry: LostInsulinEntry, now: Date) {
        lock.withLock {
            cached = (cached.filter { $0.date >= now.addingTimeInterval(-Self.retention) } + [entry]).sorted { $0.date < $1.date }
            defaults.lostInsulinEntries = cached
        }
    }

    func delete(id: UUID) {
        lock.withLock {
            cached.removeAll { $0.id == id }
            defaults.lostInsulinEntries = cached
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
        let lost = lostInsulin.entries(from: start, to: end).map(\.doseEntry)
        return Self.merged(doses, lost)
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

/// How much insulin was probably lost, and when.
struct LostInsulinEstimate: Equatable {
    /// The start of the unexplained rise
    var date: Date
    var units: LoopQuantity
}

/// Estimates lost insulin from the rise that neither insulin nor carbs explain.
///
/// The rise beyond the carb allowance since it began, divided by the insulin sensitivity, is the insulin
/// whose effect is missing so far. A dose acts gradually, so by now only the part `1 − IOB%` of it would
/// have shown: dividing by that share gives the whole dose.
///
/// The loss happens before the rise shows: the missing effect has to grow before it stands out from the
/// carb allowance. So the estimate dates the loss `detectionLag` before the rise and divides by the share
/// shown since then, which is the larger share and so the smaller estimate. Dating it at the rise itself
/// would divide by a share near zero and inflate the estimate many times over.
enum LostInsulinEstimator {
    /// How long before the rise shows the insulin is assumed to have been lost. Erring late would inflate the
    /// estimate, so this is the long end of what the insulin model makes plausible.
    static let detectionLag: TimeInterval = .minutes(30)
    /// Below this share of a dose's effect, too little has shown to tell the amount: an estimate would mostly be noise.
    static let minimumEffectShown = 0.25
    /// Only insulin delivered from this long before the loss until now can have been lost.
    static let deliveryWindow: TimeInterval = .hours(3)
    /// Smaller estimates are not offered.
    static let minimumUnits = LoopQuantity(unit: .internationalUnit, doubleValue: 0.1)
    /// Estimates are rounded down to this step, in U.
    static let increment = 0.05

    /// - Parameters:
    ///   - counteraction: The insulin counteraction of the lookback window.
    ///   - carbAllowanceRate: How fast the carbs on board may raise glucose.
    ///   - latest: The date of the latest sensor reading.
    ///   - deliveries: The doses of the delivery window and later, lost insulin negative.
    ///   - activeInsulin: The insulin on board, lost insulin already booked deducted. A cap for every estimate.
    ///   - maxBolus: The maximum bolus, a cap for every estimate.
    static func estimate(
        counteraction: [InsulinEffectMonitorInput.Rate],
        carbAllowanceRate: LoopQuantity,
        latest: Date,
        insulinSensitivity: LoopQuantity,
        insulinModel: LoopAlgorithm.InsulinModel,
        deliveries: [InsulinEffectMonitorInput.Delivery],
        activeInsulin: LoopQuantity,
        maxBolus: LoopQuantity,
        now: Date
    ) -> LostInsulinEstimate? {
        let allowance = carbAllowanceRate.doubleValue(for: .milligramsPerDeciliterPerMinute)
        let sensitivity = insulinSensitivity.doubleValue(for: .milligramsPerDeciliterPerInternationalUnit)
        guard sensitivity > 0 else { return nil }

        // The unexplained rise: from the latest rate back while each one exceeds the carb allowance
        let rates = counteraction.filter { $0.end <= latest }.sorted { $0.end < $1.end }
        guard let last = rates.last, latest.timeIntervalSince(last.end) <= .minutes(10) else { return nil }
        var excess: Double = 0
        var start: Date?
        for rate in rates.reversed() {
            let rateExcess = rate.rate.doubleValue(for: .milligramsPerDeciliterPerMinute) - allowance
            guard rateExcess > 0 else { break }
            excess += rateExcess * rate.end.timeIntervalSince(rate.start).minutes
            start = rate.start
        }
        guard let start, excess > 0 else { return nil }

        // The loss precedes the rise it causes; see `detectionLag`.
        let leak = start.addingTimeInterval(-detectionLag)
        let effectShown = 1 - insulinModel.percentEffectRemaining(at: latest.timeIntervalSince(leak))
        guard effectShown >= minimumEffectShown else { return nil }

        let estimated = excess / sensitivity / effectShown
        let cap = min(
            // Insulin that is no longer on board cannot be made up for now, whatever went missing earlier.
            activeInsulin.doubleValue(for: .internationalUnit),
            maxBolus.doubleValue(for: .internationalUnit),
            maximumUnits(lostAt: leak, deliveries: deliveries, now: now).doubleValue(for: .internationalUnit)
        )
        let units = roundedDown(min(estimated, cap))
        guard units >= minimumUnits.doubleValue(for: .internationalUnit) - 1e-9 else { return nil }
        return LostInsulinEstimate(date: leak, units: LoopQuantity(unit: .internationalUnit, doubleValue: units))
    }

    /// Down to `increment`; a value a rounding error below a step counts as the step.
    static func roundedDown(_ units: Double) -> Double {
        (units / increment + 1e-9).rounded(.down) * increment
    }

    /// The most insulin that can have been lost at `date`: delivered from `deliveryWindow` before it until now,
    /// less what is already booked as lost then. At least 0.
    static func maximumUnits(lostAt date: Date, deliveries: [InsulinEffectMonitorInput.Delivery], now: Date) -> LoopQuantity {
        let windowStart = date.addingTimeInterval(-deliveryWindow)
        let units = deliveries.reduce(0) { sum, delivery in
            sum + delivery.units(from: windowStart, to: now).doubleValue(for: .internationalUnit)
        }
        return LoopQuantity(unit: .internationalUnit, doubleValue: max(0, units))
    }
}

extension InsulinEffectMonitorInput.Delivery {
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
}

/// When Loop books lost insulin on its own, and how much.
enum LostInsulinAutoBooking {
    /// The units to book now, or nil. Books only at the monitor's highest level (which needs at most 5 g of
    /// carbs on board), at or above the glucose threshold, within the per-booking and per-period limits, and
    /// not sooner than the minimum interval after the last booking. Manual bookings count against the limits.
    static func units(for assessment: InsulinEffectAssessment, settings: InsulinEffectMonitorSettings, booked: [LostInsulinEntry], now: Date) -> LoopQuantity? {
        guard settings.isEnabled,
              settings.automaticBookingEnabled,
              assessment.level == .attention,
              let estimate = assessment.lostInsulin,
              let glucose = assessment.glucose,
              glucose >= settings.automaticBookingMinimumGlucose else {
            return nil
        }
        if let lastBooked = booked.map(\.bookedDate).max(),
           now.timeIntervalSince(lastBooked) < settings.automaticBookingMinimumInterval.doubleValue(for: .minute) * 60 {
            return nil
        }
        let periodStart = now.addingTimeInterval(-settings.automaticBookingPeriod.doubleValue(for: .minute) * 60)
        let bookedInPeriod = booked
            .filter { $0.bookedDate > periodStart }
            .reduce(0) { $0 + $1.units.doubleValue(for: .internationalUnit) }
        let remaining = settings.automaticBookingMaximumPerPeriod.doubleValue(for: .internationalUnit) - bookedInPeriod
        let units = LostInsulinEstimator.roundedDown(min(
            estimate.units.doubleValue(for: .internationalUnit),
            settings.automaticBookingMaximumPerBooking.doubleValue(for: .internationalUnit),
            remaining
        ))
        guard units >= LostInsulinEstimator.minimumUnits.doubleValue(for: .internationalUnit) - 1e-9 else {
            return nil
        }
        return LoopQuantity(unit: .internationalUnit, doubleValue: units)
    }
}
