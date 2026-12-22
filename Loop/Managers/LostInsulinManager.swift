//
//  LostInsulinManager.swift
//  Loop
//
//  Books and deletes lost insulin, works out what can be booked, and acts on the insulin effect monitor's
//  estimate after each loop cycle: books it automatically, or tells the user. The amounts come from
//  `LostInsulinEstimator` (LostInsulin.swift); see ADR 0002. Nothing in here contacts the pod (ADR 0001).
//

import Foundation
import LoopAlgorithm
import LoopCore
import LoopKit

/// What booking lost insulin needs from the latest loop cycle.
struct LostInsulinCycleState {
    /// What the pump delivered in the cycle, lost insulin already booked negative; never insulin entered by hand
    var deliveries: [LostInsulinDelivery]
    var insulinModel: LoopAlgorithm.InsulinModel
    /// In U, lost insulin already booked deducted, never below zero
    var activeInsulin: Double
    /// In U
    var maxBolus: Double
}

/// The loop that lost insulin feeds into.
@MainActor
protocol LostInsulinManagerHost: AnyObject {
    /// Nil until the first loop cycle has run
    var lostInsulinCycleState: LostInsulinCycleState? { get }
    /// The insulin the pump delivers, stored with an entry for the insulin model it is subtracted with
    var pumpInsulinType: InsulinType? { get }
    /// Lost insulin was booked or deleted: update forecast and recommendation, and tell observers.
    func lostInsulinDidChange() async
}

/// Sends the two lost insulin notifications. Tests record them instead.
@MainActor
protocol LostInsulinNotifier {
    /// Insulin seems lost; booking is left to the user.
    func suggestBooking(units: LoopQuantity, lostAt date: Date)
    /// Lost insulin was booked automatically.
    func reportAutomaticBooking(units: LoopQuantity, lostAt date: Date)
}

/// The notifications the user sees.
struct LostInsulinNotifications: LostInsulinNotifier {
    func suggestBooking(units: LoopQuantity, lostAt date: Date) {
        NotificationManager.sendLostInsulinSuggestionNotification(units: units, lostAt: date)
    }

    func reportAutomaticBooking(units: LoopQuantity, lostAt date: Date) {
        NotificationManager.sendLostInsulinBookedNotification(units: units, lostAt: date)
    }
}

@MainActor
final class LostInsulinManager {
    /// A lost insulin notification is repeated at most this often. Persisted, so a restart does not repeat it at once.
    static let notificationInterval: TimeInterval = .minutes(30)
    /// How far back the insulin effect screen counts what is already booked: about as long as insulin acts
    static let recentBookingWindow: TimeInterval = .hours(6)

    private let store: LostInsulinStore
    private weak var host: LostInsulinManagerHost?
    private let now: () -> Date
    /// Where the time of the last suggestion is kept
    private let defaults: UserDefaults
    private let notifier: LostInsulinNotifier
    private let log = DiagnosticLog(category: "LostInsulinManager")

    init(
        store: LostInsulinStore,
        host: LostInsulinManagerHost,
        now: @escaping () -> Date,
        defaults: UserDefaults = .standard,
        // Nil for the real notifications. Created in the body, not as the default value: default values are
        // evaluated outside the main actor, and the notifier is main actor-isolated.
        notifier: LostInsulinNotifier? = nil
    ) {
        self.store = store
        self.host = host
        self.now = now
        self.defaults = defaults
        self.notifier = notifier ?? LostInsulinNotifications()
    }

    /// The doses a leak starting at `date` could have swallowed, youngest first: everything delivered from three
    /// hours before it until now that has already shown part of its effect, less what is already booked as lost.
    /// Insulin given in roughly the last half hour is left out — nothing has been observed about it yet, so
    /// booking it would only cancel a correction just given. Empty until the first loop cycle has run.
    func candidates(lostFrom date: Date) -> [LostInsulinEntry.Portion] {
        guard let state = host?.lostInsulinCycleState else { return [] }
        return LostInsulinEstimator.candidatePortions(
            lostFrom: date, deliveries: state.deliveries, insulinModel: state.insulinModel, now: now()
        )
    }

    /// The most insulin that can be booked as lost from `date` on (`LostInsulinEstimator.maximum`). Nil until the
    /// first loop cycle has run, so the screen can say why.
    func maximum(at date: Date) -> LoopQuantity? {
        guard let state = host?.lostInsulinCycleState else { return nil }
        let units = LostInsulinEstimator.maximum(
            delivered: candidates(lostFrom: date).totalUnits,
            activeInsulin: state.activeInsulin,
            maxBolus: state.maxBolus
        )
        return LoopQuantity(unit: .internationalUnit, doubleValue: units)
    }

    /// Booked as lost within `recentBookingWindow`, or nil when nothing was.
    var recentlyBooked: LoopQuantity? {
        let start = now().addingTimeInterval(-Self.recentBookingWindow)
        let units = store.entries.filter { $0.bookedDate >= start }.flatMap(\.portions).totalUnits
        return units > 0 ? LoopQuantity(unit: .internationalUnit, doubleValue: units) : nil
    }

    /// Books lost insulin, capped by `maximum(at:)` and spread over the doses that delivered it in proportion to what
    /// each delivered — a leak loses the same share of everything that runs through it — and updates forecast and
    /// recommendation. Contacts no pod. Returns the entry, or nil when nothing could be booked.
    @discardableResult
    func book(units: LoopQuantity, at date: Date, isAutomatic: Bool) async -> LostInsulinEntry? {
        let bookedDate = now()
        let lostAt = min(date, bookedDate)
        let capped = min(units.doubleValue(for: .internationalUnit),
                         maximum(at: lostAt)?.doubleValue(for: .internationalUnit) ?? 0)
        let portions = LostInsulinEstimator.spread(capped, over: candidates(lostFrom: lostAt))
        guard !portions.isEmpty, capped > 0 else {
            log.default("Lost insulin not booked: nothing delivered that could have been lost from %{public}@", String(describing: lostAt))
            return nil
        }
        let entry = LostInsulinEntry(id: UUID(), date: lostAt, portions: portions, insulinType: host?.pumpInsulinType,
                                     isAutomatic: isAutomatic, bookedDate: bookedDate)
        store.add(entry, now: bookedDate)
        log.default("Booked lost insulin: %{public}@ U from %{public}@ over %{public}@ doses, automatic: %{public}@",
                    String(describing: capped), String(describing: lostAt), String(describing: portions.count), String(describing: isAutomatic))
        await host?.lostInsulinDidChange()
        return entry
    }

    func delete(_ entry: LostInsulinEntry) async {
        store.delete(id: entry.id, now: now())
        log.default("Deleted lost insulin: %{public}@ U at %{public}@", String(describing: entry.units.doubleValue(for: .internationalUnit)), String(describing: entry.date))
        await host?.lostInsulinDidChange()
    }

    /// After each loop cycle: books the estimate when automatic booking is on and its conditions are met, and
    /// otherwise suggests booking it — including when a limit kept the automatic booking from happening, or the
    /// booking itself found nothing left to book, because that is when you have to step in. Neither contacts the
    /// pod; an automatic booking's dose follows at the next pod communication (ADR 0001).
    ///
    /// - Parameters:
    ///   - estimate: Nil when no insulin seems lost, or the monitor is off
    ///   - assessment: With booked lost insulin deducted (`InsulinEffectAssessments.corrected`)
    /// - Returns: The automatic booking under way, if one was started, so a caller can wait for it.
    @discardableResult
    func handle(_ estimate: LostInsulinEstimate?, assessment: InsulinEffectAssessment, settings: LostInsulinSettings) -> Task<Void, Never>? {
        guard let estimate else {
            return nil
        }
        let date = now()
        if let units = LostInsulinAutoBooking.units(of: estimate, assessment: assessment, settings: settings,
                                                    booked: store.entries, deleted: store.deletedBookings, now: date) {
            return Task {
                guard let booked = await book(units: units, at: estimate.date, isAutomatic: true) else {
                    suggestBookingIfDue(estimate, level: assessment.level, settings: settings, at: date)
                    return
                }
                if settings.automaticBookingNotificationsEnabled {
                    notifier.reportAutomaticBooking(units: booked.units, lostAt: booked.date)
                }
            }
        }
        suggestBookingIfDue(estimate, level: assessment.level, settings: settings, at: date)
        return nil
    }

    /// The suggestion to book, when it is switched on, the level is high enough and the last one is old enough.
    private func suggestBookingIfDue(_ estimate: LostInsulinEstimate, level: InsulinEffectLevel, settings: LostInsulinSettings, at date: Date) {
        guard settings.notificationsEnabled,
              level >= settings.notificationLevel,
              defaults.lastLostInsulinNotification.map({ date.timeIntervalSince($0) >= Self.notificationInterval }) ?? true else {
            return
        }
        defaults.lastLostInsulinNotification = date
        notifier.suggestBooking(units: estimate.units, lostAt: estimate.date)
    }
}
