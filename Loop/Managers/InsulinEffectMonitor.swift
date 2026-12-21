//
//  InsulinEffectMonitor.swift
//  Loop
//
//  Flags glucose rising although insulin should be lowering it (e.g. a leaking cannula).
//  Nothing in here changes dosing. At a warning level it estimates lost insulin, which changes dosing
//  only once the user or the automatic booking books it (LostInsulin.swift).
//

import Foundation
import LoopAlgorithm
import LoopCore
import LoopKit

struct InsulinEffectMonitorSettings: Equatable {
    var isEnabled = true
    /// How fast the sensor may rise beyond what the carbs on board allow.
    var riseRateThreshold = LoopQuantity(unit: .milligramsPerDeciliterPerMinute, doubleValue: 1.5)
    var minimumInsulinOnBoard = LoopQuantity(unit: .internationalUnit, doubleValue: 1)
    /// Insulin counteraction beyond what the carbs on board allow.
    var unexplainedRateThreshold = LoopQuantity(unit: .milligramsPerDeciliterPerMinute, doubleValue: 2)
    /// How far above Loop's forecast within 30 min.
    var discrepancyThreshold = LoopQuantity(unit: .milligramsPerDeciliter, doubleValue: 30)
    /// Carbs on board are allowed to raise glucose as if all were absorbed within this time.
    var carbAllowanceDuration = LoopQuantity(unit: .minute, doubleValue: 180)

    // Lost insulin (`LostInsulin.swift`). Booking it changes dosing; the monitor itself does not.

    /// Notify when insulin seems lost and booking is left to the user.
    var lostInsulinNotificationsEnabled = true
    /// The lowest shown level that is notified about. Below it the estimate is only on the screen.
    var lostInsulinNotificationLevel: InsulinEffectLevel = .watch
    /// Book the estimated lost insulin without asking, within the limits below.
    var automaticBookingEnabled = false
    /// Notify after each automatic booking.
    var automaticBookingNotificationsEnabled = true
    var automaticBookingMaximumPerBooking = LoopQuantity(unit: .internationalUnit, doubleValue: 1.5)
    /// Booked within `automaticBookingPeriod`, manual bookings included.
    var automaticBookingMaximumPerPeriod = LoopQuantity(unit: .internationalUnit, doubleValue: 3)
    var automaticBookingPeriod = LoopQuantity(unit: .minute, doubleValue: 180)
    /// Since the last booking, manual or automatic.
    var automaticBookingMinimumInterval = LoopQuantity(unit: .minute, doubleValue: 30)
    /// Glucose at or above which Loop books on its own.
    var automaticBookingMinimumGlucose = LoopQuantity(unit: .milligramsPerDeciliter, doubleValue: 180)
}

/// Stored as plain numbers in fixed units, under the keys of earlier versions, so saved settings carry over.
extension InsulinEffectMonitorSettings: Codable {
    private enum CodingKeys: String, CodingKey {
        case isEnabled
        case riseRateThreshold
        case minimumInsulinOnBoard
        case unexplainedRateThreshold
        case discrepancyThreshold
        case carbAllowanceDuration = "carbAllowanceMinutes"
        case lostInsulinNotificationsEnabled
        case lostInsulinNotificationLevel
        case automaticBookingEnabled
        case automaticBookingNotificationsEnabled
        case automaticBookingMaximumPerBooking
        case automaticBookingMaximumPerPeriod
        case automaticBookingPeriod = "automaticBookingPeriodMinutes"
        case automaticBookingMinimumInterval = "automaticBookingMinimumIntervalMinutes"
        case automaticBookingMinimumGlucose
    }

    private static let storedUnits: [CodingKeys: LoopUnit] = [
        .riseRateThreshold: .milligramsPerDeciliterPerMinute,
        .minimumInsulinOnBoard: .internationalUnit,
        .unexplainedRateThreshold: .milligramsPerDeciliterPerMinute,
        .discrepancyThreshold: .milligramsPerDeciliter,
        .carbAllowanceDuration: .minute,
        .automaticBookingMaximumPerBooking: .internationalUnit,
        .automaticBookingMaximumPerPeriod: .internationalUnit,
        .automaticBookingPeriod: .minute,
        .automaticBookingMinimumInterval: .minute,
        .automaticBookingMinimumGlucose: .milligramsPerDeciliter,
    ]

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let defaults = InsulinEffectMonitorSettings()
        func quantity(_ key: CodingKeys, _ defaultValue: LoopQuantity) throws -> LoopQuantity {
            guard let value = try container.decodeIfPresent(Double.self, forKey: key), let unit = Self.storedUnits[key] else {
                return defaultValue
            }
            return LoopQuantity(unit: unit, doubleValue: value)
        }
        self.init(
            isEnabled: try container.decodeIfPresent(Bool.self, forKey: .isEnabled) ?? defaults.isEnabled,
            riseRateThreshold: try quantity(.riseRateThreshold, defaults.riseRateThreshold),
            minimumInsulinOnBoard: try quantity(.minimumInsulinOnBoard, defaults.minimumInsulinOnBoard),
            unexplainedRateThreshold: try quantity(.unexplainedRateThreshold, defaults.unexplainedRateThreshold),
            discrepancyThreshold: try quantity(.discrepancyThreshold, defaults.discrepancyThreshold),
            carbAllowanceDuration: try quantity(.carbAllowanceDuration, defaults.carbAllowanceDuration),
            lostInsulinNotificationsEnabled: try container.decodeIfPresent(Bool.self, forKey: .lostInsulinNotificationsEnabled) ?? defaults.lostInsulinNotificationsEnabled,
            lostInsulinNotificationLevel: try container.decodeIfPresent(InsulinEffectLevel.self, forKey: .lostInsulinNotificationLevel) ?? defaults.lostInsulinNotificationLevel,
            automaticBookingEnabled: try container.decodeIfPresent(Bool.self, forKey: .automaticBookingEnabled) ?? defaults.automaticBookingEnabled,
            automaticBookingNotificationsEnabled: try container.decodeIfPresent(Bool.self, forKey: .automaticBookingNotificationsEnabled) ?? defaults.automaticBookingNotificationsEnabled,
            automaticBookingMaximumPerBooking: try quantity(.automaticBookingMaximumPerBooking, defaults.automaticBookingMaximumPerBooking),
            automaticBookingMaximumPerPeriod: try quantity(.automaticBookingMaximumPerPeriod, defaults.automaticBookingMaximumPerPeriod),
            automaticBookingPeriod: try quantity(.automaticBookingPeriod, defaults.automaticBookingPeriod),
            automaticBookingMinimumInterval: try quantity(.automaticBookingMinimumInterval, defaults.automaticBookingMinimumInterval),
            automaticBookingMinimumGlucose: try quantity(.automaticBookingMinimumGlucose, defaults.automaticBookingMinimumGlucose)
        )
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        func encode(_ quantity: LoopQuantity, _ key: CodingKeys) throws {
            guard let unit = Self.storedUnits[key] else { return }
            try container.encode(quantity.doubleValue(for: unit), forKey: key)
        }
        try container.encode(isEnabled, forKey: .isEnabled)
        try encode(riseRateThreshold, .riseRateThreshold)
        try encode(minimumInsulinOnBoard, .minimumInsulinOnBoard)
        try encode(unexplainedRateThreshold, .unexplainedRateThreshold)
        try encode(discrepancyThreshold, .discrepancyThreshold)
        try encode(carbAllowanceDuration, .carbAllowanceDuration)
        try container.encode(lostInsulinNotificationsEnabled, forKey: .lostInsulinNotificationsEnabled)
        try container.encode(lostInsulinNotificationLevel, forKey: .lostInsulinNotificationLevel)
        try container.encode(automaticBookingEnabled, forKey: .automaticBookingEnabled)
        try container.encode(automaticBookingNotificationsEnabled, forKey: .automaticBookingNotificationsEnabled)
        try encode(automaticBookingMaximumPerBooking, .automaticBookingMaximumPerBooking)
        try encode(automaticBookingMaximumPerPeriod, .automaticBookingMaximumPerPeriod)
        try encode(automaticBookingPeriod, .automaticBookingPeriod)
        try encode(automaticBookingMinimumInterval, .automaticBookingMinimumInterval)
        try encode(automaticBookingMinimumGlucose, .automaticBookingMinimumGlucose)
    }
}

struct InsulinEffectMonitorInput {
    struct Reading {
        let date: Date
        let glucose: LoopQuantity
        /// As reported by the sensor
        let trendRate: LoopQuantity?
    }

    struct Rate {
        let start: Date
        let end: Date
        /// A glucose rate, e.g. mg/dL/min
        let rate: LoopQuantity
    }

    struct Change {
        let end: Date
        let change: LoopQuantity
    }

    var now: Date
    /// Chronological
    var readings: [Reading]
    var counteraction: [Rate]
    /// What the entered carbs explain, interval by interval, from Loop's own dynamic absorption. Read only by the
    /// lost insulin estimate; the monitor's own checks use the flat allowance from `carbRatio`.
    var carbEffects: [Rate] = []
    var discrepancies: [Change]
    var insulinOnBoard: LoopQuantity?
    var carbsOnBoard: LoopQuantity?
    /// A glucose change per insulin unit, e.g. mg/dL/U
    var insulinSensitivity: LoopQuantity?
    /// g/U
    var carbRatio: LoopQuantity?

    /// Insulin delivered, lost insulin negative
    struct Delivery {
        let start: Date
        let end: Date
        let units: LoopQuantity
    }

    // For the lost insulin estimate
    var deliveries: [Delivery] = []
    var maxBolus: LoopQuantity?
    var insulinModel: LoopAlgorithm.InsulinModel?
}

struct InsulinEffectAssessment: Equatable {
    enum Signal {
        case fastRise
        case unexplainedRise
        case aboveForecast
        case correctionNotWorking
    }

    /// Shown level: rises only once `signalLevel` has held for two evaluations.
    var level: InsulinEffectLevel
    /// Level of this evaluation alone
    var signalLevel: InsulinEffectLevel
    var signals: Set<Signal> = []
    var date: Date
    var glucose: LoopQuantity?
    var riseRate: LoopQuantity?
    var counteractionRate: LoopQuantity?
    var carbAllowanceRate: LoopQuantity?
    var discrepancy: LoopQuantity?
    var hourChange: LoopQuantity?
    /// How far the insulin of the last hour should have lowered glucose
    var expectedHourDrop: LoopQuantity?
    var insulinOnBoard: LoopQuantity?
    var carbsOnBoard: LoopQuantity?
    /// Set only while `level` is a warning level and at most `maximumCarbsOnBoard` are active
    var lostInsulin: LostInsulinEstimate?

    static func unknown(at date: Date) -> InsulinEffectAssessment {
        InsulinEffectAssessment(level: .unknown, signalLevel: .unknown, date: date)
    }
}

enum InsulinEffectMonitor {
    static let maximumReadingAge: TimeInterval = 15 * 60
    static let trendWindow: TimeInterval = 20 * 60
    static let minimumTrendReadings = 3
    static let correctionGlucose = LoopQuantity(unit: .milligramsPerDeciliter, doubleValue: 180)
    static let minimumExpectedHourDrop = LoopQuantity(unit: .milligramsPerDeciliter, doubleValue: 30)
    /// Above this, rises may be meal rises: at most `.watch`, and never a lost insulin estimate.
    static let maximumCarbsOnBoard = LoopQuantity(unit: .gram, doubleValue: 5)
    static let lookback: TimeInterval = 90 * 60

    // The arithmetic below runs on plain numbers in these units.
    private static let glucoseUnit = LoopUnit.milligramsPerDeciliter
    private static let rateUnit = LoopUnit.milligramsPerDeciliterPerMinute
    private static let insulinUnit = LoopUnit.internationalUnit
    private static let carbUnit = LoopUnit.gram

    static func assess(_ input: InsulinEffectMonitorInput, settings: InsulinEffectMonitorSettings) -> InsulinEffectAssessment {
        guard settings.isEnabled,
              let latest = input.readings.last,
              input.now.timeIntervalSince(latest.date) <= maximumReadingAge,
              let insulinOnBoard = input.insulinOnBoard?.doubleValue(for: insulinUnit) else {
            return .unknown(at: input.now)
        }
        let recent = input.readings.filter { $0.date > latest.date.addingTimeInterval(-trendWindow) }
        guard recent.count >= minimumTrendReadings else {
            return .unknown(at: input.now)
        }

        let latestGlucose = latest.glucose.doubleValue(for: glucoseUnit)
        let carbsOnBoard = input.carbsOnBoard?.doubleValue(for: carbUnit) ?? 0
        // A flat allowance from the carbs on board, not Loop's dynamic absorption: dynamic absorption adapts to the
        // observed rise, so it would explain away the very rise the monitor looks for.
        var carbAllowanceRate: Double?
        if carbsOnBoard <= 0 {
            carbAllowanceRate = 0
        } else if let sensitivity = input.insulinSensitivity?.doubleValue(for: .milligramsPerDeciliterPerInternationalUnit),
                  let carbRatio = input.carbRatio?.doubleValue(for: .gramsPerUnit), carbRatio > 0 {
            carbAllowanceRate = carbsOnBoard * sensitivity / carbRatio / settings.carbAllowanceDuration.doubleValue(for: .minute)
        }

        let riseRate = latest.trendRate?.doubleValue(for: rateUnit) ?? slope(of: recent)
        let counteractionRate = meanRate(input.counteraction, from: latest.date.addingTimeInterval(-trendWindow), to: latest.date)
        let discrepancy = input.discrepancies.last { $0.end > latest.date.addingTimeInterval(-10 * 60) }?.change.doubleValue(for: glucoseUnit)
        var hourChange: Double?
        var expectedHourDrop: Double?
        let hourAgo = input.readings
            .filter { (TimeInterval.minutes(50)...TimeInterval.minutes(70)).contains(latest.date.timeIntervalSince($0.date)) }
            .min { abs(latest.date.timeIntervalSince($0.date) - .hours(1)) < abs(latest.date.timeIntervalSince($1.date) - .hours(1)) }
        if let hourAgo {
            let change = latestGlucose - hourAgo.glucose.doubleValue(for: glucoseUnit)
            hourChange = change
            // Counteraction is the observed change minus the insulin effect, so the insulin effect is what remains.
            expectedHourDrop = integral(input.counteraction, from: hourAgo.date, to: latest.date) - change
        }

        var signals = Set<InsulinEffectAssessment.Signal>()
        let hasInsulin = insulinOnBoard >= settings.minimumInsulinOnBoard.doubleValue(for: insulinUnit)
        // Falling slower than forecast is not a rise; only a correction that stalls (checked below) matters then.
        let isRising = (riseRate ?? 0) > 0
        if let riseRate, let allowance = carbAllowanceRate,
           hasInsulin, riseRate - allowance >= settings.riseRateThreshold.doubleValue(for: rateUnit) {
            signals.insert(.fastRise)
        }
        if isRising, let counteraction = counteractionRate, let allowance = carbAllowanceRate,
           counteraction - allowance >= settings.unexplainedRateThreshold.doubleValue(for: rateUnit) {
            signals.insert(.unexplainedRise)
        }
        if isRising, let discrepancy, discrepancy >= settings.discrepancyThreshold.doubleValue(for: glucoseUnit) {
            signals.insert(.aboveForecast)
        }
        if let hourChange, let expectedDrop = expectedHourDrop,
           expectedDrop >= minimumExpectedHourDrop.doubleValue(for: glucoseUnit),
           -hourChange <= expectedDrop / 3,
           latestGlucose >= correctionGlucose.doubleValue(for: glucoseUnit),
           carbsOnBoard <= maximumCarbsOnBoard.doubleValue(for: carbUnit) {
            signals.insert(.correctionNotWorking)
        }

        var level = InsulinEffectLevel.normal
        if signals.contains(.correctionNotWorking)
            || (signals.contains(.fastRise) && (signals.contains(.unexplainedRise) || signals.contains(.aboveForecast)))
            || (signals.contains(.unexplainedRise) && signals.contains(.aboveForecast)) {
            level = .attention
        } else if !signals.isEmpty {
            level = .watch
        }
        if carbsOnBoard > maximumCarbsOnBoard.doubleValue(for: carbUnit) {
            level = min(level, .watch)
        }

        var assessment = InsulinEffectAssessment(level: level, signalLevel: level, signals: signals, date: input.now)
        assessment.glucose = latest.glucose
        assessment.insulinOnBoard = input.insulinOnBoard
        assessment.carbsOnBoard = LoopQuantity(unit: carbUnit, doubleValue: carbsOnBoard)
        assessment.carbAllowanceRate = carbAllowanceRate.map { LoopQuantity(unit: rateUnit, doubleValue: $0) }
        assessment.riseRate = riseRate.map { LoopQuantity(unit: rateUnit, doubleValue: $0) }
        assessment.counteractionRate = counteractionRate.map { LoopQuantity(unit: rateUnit, doubleValue: $0) }
        assessment.discrepancy = discrepancy.map { LoopQuantity(unit: glucoseUnit, doubleValue: $0) }
        assessment.hourChange = hourChange.map { LoopQuantity(unit: glucoseUnit, doubleValue: $0) }
        assessment.expectedHourDrop = expectedHourDrop.map { LoopQuantity(unit: glucoseUnit, doubleValue: $0) }
        // From the first warning level on, but never with more than `maximumCarbsOnBoard` active: a rise during a meal
        // has a likelier explanation than a leak, and dynamic absorption is least reliable while carbs are still
        // absorbing. The carb limit is its own condition here, not a by-product of the level.
        // `persisting` drops the estimate again while the level is still held back.
        if level.isWarning, carbsOnBoard <= maximumCarbsOnBoard.doubleValue(for: carbUnit),
           let sensitivity = input.insulinSensitivity, let insulinModel = input.insulinModel, let maxBolus = input.maxBolus {
            assessment.lostInsulin = LostInsulinEstimator.estimate(
                counteraction: input.counteraction,
                carbEffects: input.carbEffects,
                latest: latest.date,
                insulinSensitivity: sensitivity,
                insulinModel: insulinModel,
                deliveries: input.deliveries,
                activeInsulin: LoopQuantity(unit: insulinUnit, doubleValue: insulinOnBoard),
                maxBolus: maxBolus,
                now: input.now
            )
        }
        return assessment
    }

    /// Lets `current` rise above the previous evaluation only when the previous one, at most `maximumReadingAge` old,
    /// already signalled at least that level. Falls immediately.
    ///
    /// A lost insulin estimate goes with the shown level, not with this evaluation's signal: while the level is still
    /// held back, the screen reads a lower level, and an estimate under it would invite dosing for a rise the monitor
    /// has not confirmed.
    static func persisting(_ current: InsulinEffectAssessment, after previous: InsulinEffectAssessment?) -> InsulinEffectAssessment {
        guard current.signalLevel != .unknown else {
            return current
        }
        var heldLevel = InsulinEffectLevel.normal
        if let previous, current.date.timeIntervalSince(previous.date) <= maximumReadingAge {
            heldLevel = max(previous.signalLevel, .normal)
        }
        var result = current
        result.level = min(current.signalLevel, heldLevel)
        if !result.level.isWarning {
            result.lostInsulin = nil
        }
        return result
    }

    /// Least-squares slope, in `rateUnit`.
    private static func slope(of readings: [InsulinEffectMonitorInput.Reading]) -> Double? {
        guard readings.count >= 2, let first = readings.first?.date else { return nil }
        let points = readings.map { (x: $0.date.timeIntervalSince(first) / 60, y: $0.glucose.doubleValue(for: glucoseUnit)) }
        let meanX = points.reduce(0) { $0 + $1.x } / Double(points.count)
        let meanY = points.reduce(0) { $0 + $1.y } / Double(points.count)
        let denominator = points.reduce(0) { $0 + ($1.x - meanX) * ($1.x - meanX) }
        guard denominator > 0 else { return nil }
        return points.reduce(0) { $0 + ($1.x - meanX) * ($1.y - meanY) } / denominator
    }

    /// Time-weighted mean of the rates overlapping the range, in `rateUnit`.
    private static func meanRate(_ rates: [InsulinEffectMonitorInput.Rate], from start: Date, to end: Date) -> Double? {
        let seconds = rates.reduce(0) { $0 + overlap(of: $1, from: start, to: end) }
        return seconds > 0 ? integral(rates, from: start, to: end) * 60 / seconds : nil
    }

    /// Sum of rate x overlapping minutes, in `glucoseUnit`.
    private static func integral(_ rates: [InsulinEffectMonitorInput.Rate], from start: Date, to end: Date) -> Double {
        rates.reduce(0) { $0 + $1.rate.doubleValue(for: rateUnit) * overlap(of: $1, from: start, to: end) / 60 }
    }

    private static func overlap(of rate: InsulinEffectMonitorInput.Rate, from start: Date, to end: Date) -> TimeInterval {
        max(0, min(rate.end, end).timeIntervalSince(max(rate.start, start)))
    }
}

extension InsulinEffectMonitorInput {
    /// From the last loop cycle's algorithm input and output; readings are added separately.
    init(now: Date, input: StoredDataAlgorithmInput, output: AlgorithmOutput<StoredCarbEntry>) {
        let start = now.addingTimeInterval(-InsulinEffectMonitor.lookback)
        self.init(
            now: now,
            readings: [],
            counteraction: output.effects.insulinCounteraction
                .filter { $0.endDate >= start }
                .map { Rate(start: $0.startDate, end: $0.endDate, rate: LoopQuantity(unit: .milligramsPerDeciliterPerSecond, doubleValue: $0.mgdlPerSecond)) },
            // `output.effects.carbs` only reaches back as far as retrospective correction needs, which is shorter than
            // the lookback, so the effect is recomputed from the same absorption status over the whole window.
            carbEffects: Self.rates(of: output.effects.carbStatus.dynamicGlucoseEffects(
                from: start,
                to: now,
                carbRatios: input.carbRatio,
                insulinSensitivitiesMgdlPerUnit: input.sensitivityMgdlPerUnit,
                absorptionModel: input.carbAbsorptionModel.model
            )),
            discrepancies: output.effects.retrospectiveGlucoseDiscrepancies
                .filter { $0.endDate >= start }
                .map { Change(end: $0.endDate, change: LoopQuantity(unit: .milligramsPerDeciliter, doubleValue: $0.mgdl)) },
            insulinOnBoard: output.activeInsulin.map { LoopQuantity(unit: .internationalUnit, doubleValue: $0) },
            carbsOnBoard: output.activeCarbs.map { LoopQuantity(unit: .gram, doubleValue: $0) },
            insulinSensitivity: input.sensitivityMgdlPerUnit.closestPrior(to: now).map { LoopQuantity(unit: .milligramsPerDeciliterPerInternationalUnit, doubleValue: $0.value) },
            carbRatio: input.carbRatio.closestPrior(to: now).map { LoopQuantity(unit: .gramsPerUnit, doubleValue: $0.value) },
            deliveries: Delivery.throughThePump(input.doses.filter { $0.endDate >= start.addingTimeInterval(-LostInsulinEstimator.deliveryWindow) }),
            maxBolus: LoopQuantity(unit: .internationalUnit, doubleValue: input.maxBolus),
            insulinModel: input.recommendationInsulinModel
        )
    }

    /// A cumulative glucose effect as the rate of each of its intervals.
    static func rates(of effects: [LoopAlgorithm.GlucoseEffect]) -> [Rate] {
        zip(effects, effects.dropFirst()).compactMap { previous, current in
            let minutes = current.startDate.timeIntervalSince(previous.startDate).minutes
            guard minutes > 0 else { return nil }
            let change = current.mgdl - previous.mgdl
            return Rate(
                start: previous.startDate,
                end: current.startDate,
                rate: LoopQuantity(unit: .milligramsPerDeciliterPerMinute, doubleValue: change / minutes)
            )
        }
    }

    /// Sensor readings of the lookback window, chronological; calibrations and manual entries are skipped.
    static func readings(from samples: [StoredGlucoseSample], now: Date) -> [Reading] {
        let start = now.addingTimeInterval(-InsulinEffectMonitor.lookback)
        return samples
            .filter { $0.startDate >= start && !$0.isDisplayOnly && !$0.wasUserEntered }
            .sorted { $0.startDate < $1.startDate }
            .map { Reading(date: $0.startDate, glucose: $0.quantity, trendRate: $0.trendRate) }
    }
}
