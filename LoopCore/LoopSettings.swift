//
//  LoopSettings.swift
//  Loop
//
//  Copyright © 2017 LoopKit Authors. All rights reserved.
//

import HealthKit
import LoopKit
import SwiftUI
import UIKit

public extension AutomaticDosingStrategy {
    var title: String {
        switch self {
        case .tempBasalOnly:
            return LocalizedString("Temp Basal Only", comment: "Title string for temp basal only dosing strategy")
        case .automaticBolus:
            return LocalizedString("Automatic Bolus", comment: "Title string for automatic bolus dosing strategy")
        }
    }
}

public struct LoopSettings: Equatable {
    public var dosingEnabled = false

    public var glucoseTargetRangeSchedule: GlucoseRangeSchedule?

    public var insulinSensitivitySchedule: InsulinSensitivitySchedule?

    public var basalRateSchedule: BasalRateSchedule?

    public var carbRatioSchedule: CarbRatioSchedule?

    public var preMealTargetRange: ClosedRange<LoopQuantity>?

    public var overridePresets: [TemporaryPreset] = []

    public var maximumBasalRatePerHour: Double?

    public var maximumBolus: Double?

    public var suspendThreshold: GlucoseThreshold? = nil
    
    public var automaticDosingStrategy: AutomaticDosingStrategy = .tempBasalOnly

    public var defaultRapidActingModel: ExponentialInsulinModelPreset?

    /// Pod communication throttling (ADR 0001).
    public var podCommunication = PodCommunicationSettings()

    public static let defaultGlucoseUrgentLow: Double = 54
    public static let defaultGlucoseLow: Double = 70
    public static let defaultGlucoseHigh: Double = 180
    public static let defaultGlucoseUrgentHigh: Double = 250

    /// Bounds accepted by the glucose display range editor, in mg/dL.
    public static let glucoseDisplayRangeBounds: ClosedRange<Double> = 40...400

    /// Thresholds, in mg/dL, that colour glucose values on the phone, the watch and the Live Activity. Independent of
    /// the therapy correction range and of Loop's own CGM status colours.
    public var glucoseDisplayRange = GlucoseDisplayRange()

    public var glucoseUnit: LoopUnit? {
        return glucoseTargetRangeSchedule?.unit
    }

    public init(
        dosingEnabled: Bool = false,
        glucoseTargetRangeSchedule: GlucoseRangeSchedule? = nil,
        insulinSensitivitySchedule: InsulinSensitivitySchedule? = nil,
        basalRateSchedule: BasalRateSchedule? = nil,
        carbRatioSchedule: CarbRatioSchedule? = nil,
        preMealTargetRange: ClosedRange<LoopQuantity>? = nil,
        overridePresets: [TemporaryPreset]? = nil,
        maximumBasalRatePerHour: Double? = nil,
        maximumBolus: Double? = nil,
        suspendThreshold: GlucoseThreshold? = nil,
        automaticDosingStrategy: AutomaticDosingStrategy = .tempBasalOnly,
        defaultRapidActingModel: ExponentialInsulinModelPreset? = nil
    ) {
        self.dosingEnabled = dosingEnabled
        self.glucoseTargetRangeSchedule = glucoseTargetRangeSchedule
        self.insulinSensitivitySchedule = insulinSensitivitySchedule
        self.basalRateSchedule = basalRateSchedule
        self.carbRatioSchedule = carbRatioSchedule
        self.preMealTargetRange = preMealTargetRange
        self.overridePresets = overridePresets ?? []
        self.maximumBasalRatePerHour = maximumBasalRatePerHour
        self.maximumBolus = maximumBolus
        self.suspendThreshold = suspendThreshold
        self.automaticDosingStrategy = automaticDosingStrategy
        self.defaultRapidActingModel = defaultRapidActingModel
    }
}

extension LoopSettings: RawRepresentable {
    public typealias RawValue = [String: Any]
    private static let version = 1
    fileprivate static let codingGlucoseUnit = LoopUnit.milligramsPerDeciliter

    public init?(rawValue: RawValue) {
        guard
            let version = rawValue["version"] as? Int,
            version == LoopSettings.version
        else {
            return nil
        }

        if let dosingEnabled = rawValue["dosingEnabled"] as? Bool {
            self.dosingEnabled = dosingEnabled
        }

        if let glucoseRangeScheduleRawValue = rawValue["glucoseTargetRangeSchedule"] as? GlucoseRangeSchedule.RawValue {
            self.glucoseTargetRangeSchedule = GlucoseRangeSchedule(rawValue: glucoseRangeScheduleRawValue)

            // Migrate the glucose range schedule override targets
            if let overrideRangesRawValue = glucoseRangeScheduleRawValue["overrideRanges"] as? [String: DoubleRange.RawValue] {
                if let preMealTargetRawValue = overrideRangesRawValue["preMeal"] {
                    self.preMealTargetRange = DoubleRange(rawValue: preMealTargetRawValue)?.quantityRange(for: LoopSettings.codingGlucoseUnit)
                }
            }
        }

        if let rawPreMealTargetRange = rawValue["preMealTargetRange"] as? DoubleRange.RawValue {
            self.preMealTargetRange = DoubleRange(rawValue: rawPreMealTargetRange)?.quantityRange(for: LoopSettings.codingGlucoseUnit)
        }
        
        if let rawPresets = rawValue["overridePresets"] as? [TemporaryPreset.RawValue] {
            self.overridePresets = rawPresets.compactMap(TemporaryPreset.init(rawValue:))
        }

        self.maximumBasalRatePerHour = rawValue["maximumBasalRatePerHour"] as? Double

        self.maximumBolus = rawValue["maximumBolus"] as? Double

        if let rawThreshold = rawValue["minimumBGGuard"] as? GlucoseThreshold.RawValue {
            self.suspendThreshold = GlucoseThreshold(rawValue: rawThreshold)
        }
        
        if let rawDosingStrategy = rawValue["dosingStrategy"] as? AutomaticDosingStrategy.RawValue,
            let automaticDosingStrategy = AutomaticDosingStrategy(rawValue: rawDosingStrategy)
        {
            self.automaticDosingStrategy = automaticDosingStrategy
        }

        self.podCommunication = PodCommunicationSettings(storedValue: { rawValue[$0.rawValue] })
        self.glucoseDisplayRange = GlucoseDisplayRange(storedValue: { rawValue[$0.rawValue] as? Double })
    }

    public var rawValue: RawValue {
        var raw: RawValue = [
            "version": LoopSettings.version,
            "dosingEnabled": dosingEnabled,
            "overridePresets": overridePresets.map { $0.rawValue }
        ]

        raw["glucoseTargetRangeSchedule"] = glucoseTargetRangeSchedule?.rawValue
        raw["preMealTargetRange"] = preMealTargetRange?.doubleRange(for: LoopSettings.codingGlucoseUnit).rawValue
        raw["maximumBasalRatePerHour"] = maximumBasalRatePerHour
        raw["maximumBolus"] = maximumBolus
        raw["minimumBGGuard"] = suspendThreshold?.rawValue
        raw["dosingStrategy"] = automaticDosingStrategy.rawValue
        for key in PodCommunicationSettings.StoredKey.allCases {
            raw[key.rawValue] = podCommunication.storedValue(for: key)
        }
        for key in GlucoseDisplayRange.StoredKey.allCases {
            raw[key.rawValue] = glucoseDisplayRange.storedValue(for: key)
        }
        
        return raw
    }
}

/// The pod communication throttling options (ADR 0001).
public struct PodCommunicationSettings: Equatable {
    /// Smallest allowed value for `interval`.
    public static let minimumInterval: TimeInterval = .minutes(5)

    /// Largest allowed value for `interval`.
    public static let maximumInterval: TimeInterval = .minutes(60)

    /// Value for `interval` when the user has not chosen one yet.
    public static let defaultInterval: TimeInterval = .minutes(15)

    public static func clampedInterval(_ interval: TimeInterval) -> TimeInterval {
        min(max(interval, minimumInterval), maximumInterval)
    }

    /// When `true`, pod communication is throttled to `interval`. The loop cycle itself keeps running on
    /// every CGM reading; only suspends and stopping a high temp basal bypass the interval.
    public var isIntervalEnabled: Bool

    /// The pod communication interval, applied when `isIntervalEnabled` is `true`. Always within
    /// `minimumInterval...maximumInterval`.
    public var interval: TimeInterval {
        didSet {
            interval = Self.clampedInterval(interval)
        }
    }

    /// Background sync skipping: no routine sync while the app is in the background. Never blocks an
    /// automatic dose.
    public var skipsRoutineSyncInBackground: Bool

    public init(isIntervalEnabled: Bool = false, interval: TimeInterval = defaultInterval, skipsRoutineSyncInBackground: Bool = false) {
        self.isIntervalEnabled = isIntervalEnabled
        self.interval = Self.clampedInterval(interval)
        self.skipsRoutineSyncInBackground = skipsRoutineSyncInBackground
    }

    /// The names the values are stored under, in LoopSettings' raw value and (prefixed) in UserDefaults.
    /// They keep the names of earlier versions, so stored settings carry over.
    public enum StoredKey: String, CaseIterable {
        case isIntervalEnabled = "customLoopIntervalEnabled"
        case interval = "customLoopInterval"
        case skipsRoutineSyncInBackground = "suppressPodCommunicationInBackground"
    }

    /// Builds the settings from stored values; a missing value keeps its default.
    public init(storedValue: (StoredKey) -> Any?) {
        self.init(
            isIntervalEnabled: storedValue(.isIntervalEnabled) as? Bool ?? false,
            interval: storedValue(.interval) as? TimeInterval ?? Self.defaultInterval,
            skipsRoutineSyncInBackground: storedValue(.skipsRoutineSyncInBackground) as? Bool ?? false
        )
    }

    public func storedValue(for key: StoredKey) -> Any {
        switch key {
        case .isIntervalEnabled: return isIntervalEnabled
        case .interval: return interval
        case .skipsRoutineSyncInBackground: return skipsRoutineSyncInBackground
        }
    }
}

/// How a glucose value should be presented relative to the user's configured display range.
public enum GlucoseDisplayTier: Int {
    case inRange
    case outOfRange
    case urgent
}

extension GlucoseDisplayTier {
    // The system colours on the phone, the watch and the Live Activity alike.
    #if os(watchOS)
    private static let inRangeColor = UIColor(Color.green)
    private static let outOfRangeColor = UIColor(Color.orange)
    private static let urgentColor = UIColor(Color.red)
    #else
    private static let inRangeColor = UIColor.systemGreen
    private static let outOfRangeColor = UIColor.systemOrange
    private static let urgentColor = UIColor.systemRed
    #endif

    public var color: UIColor {
        switch self {
        case .inRange:
            return Self.inRangeColor
        case .outOfRange:
            return Self.outOfRangeColor
        case .urgent:
            return Self.urgentColor
        }
    }

    /// Slightly translucent so overlapping chart points and lines stay readable.
    public var chartColor: UIColor {
        color.withAlphaComponent(0.8)
    }
}

extension GlucoseTrend {
    /// Colours trend arrows on the phone and the watch alike.
    public var displayTier: GlucoseDisplayTier {
        switch self {
        case .flat:
            return .inRange
        case .up, .down:
            return .outOfRange
        case .upUp, .downDown, .upUpUp, .downDownDown:
            return .urgent
        }
    }
}

/// Whether delivered insulin is lowering glucose as Loop expects; computed on the phone, shown in the app and on the watch.
public enum InsulinEffectLevel: Int, Comparable, Codable, CaseIterable {
    case unknown
    case normal
    case watch
    case attention

    public var isWarning: Bool {
        self >= .watch
    }

    public static func < (lhs: InsulinEffectLevel, rhs: InsulinEffectLevel) -> Bool {
        lhs.rawValue < rhs.rawValue
    }
}

/// The four thresholds, in mg/dL, that colour glucose values on the phone, the watch and the Live Activity.
public struct GlucoseDisplayRange: Codable, Hashable {
    public var urgentLow: Double
    public var low: Double
    public var high: Double
    public var urgentHigh: Double

    /// Smallest gap enforced between adjacent thresholds, in mg/dL.
    private static let minimumSeparation: Double = 1

    public init(urgentLow: Double = LoopSettings.defaultGlucoseUrgentLow,
                low: Double = LoopSettings.defaultGlucoseLow,
                high: Double = LoopSettings.defaultGlucoseHigh,
                urgentHigh: Double = LoopSettings.defaultGlucoseUrgentHigh)
    {
        let bounds = LoopSettings.glucoseDisplayRangeBounds
        self.urgentLow = min(max(urgentLow, bounds.lowerBound), bounds.upperBound)
        self.low = max(low, self.urgentLow + Self.minimumSeparation)
        self.high = max(high, self.low + Self.minimumSeparation)
        self.urgentHigh = min(max(urgentHigh, self.high + Self.minimumSeparation), bounds.upperBound)
    }

    /// The names the thresholds are stored under, in LoopSettings' raw value and (prefixed) in UserDefaults.
    public enum StoredKey: String, CaseIterable {
        case urgentLow = "glucoseUrgentLow"
        case low = "glucoseLow"
        case high = "glucoseHigh"
        case urgentHigh = "glucoseUrgentHigh"
    }

    /// Builds the range from stored thresholds; a missing one keeps its default.
    public init(storedValue: (StoredKey) -> Double?) {
        let defaultRange = GlucoseDisplayRange()
        self.init(
            urgentLow: storedValue(.urgentLow) ?? defaultRange.urgentLow,
            low: storedValue(.low) ?? defaultRange.low,
            high: storedValue(.high) ?? defaultRange.high,
            urgentHigh: storedValue(.urgentHigh) ?? defaultRange.urgentHigh
        )
    }

    public func storedValue(for key: StoredKey) -> Double {
        switch key {
        case .urgentLow: return urgentLow
        case .low: return low
        case .high: return high
        case .urgentHigh: return urgentHigh
        }
    }

    public func isUrgent(_ quantity: LoopQuantity) -> Bool {
        let value = quantity.doubleValue(for: .milligramsPerDeciliter)
        return value < urgentLow || value > urgentHigh
    }

    /// Where `quantity` falls relative to these thresholds.
    public func tier(for quantity: LoopQuantity) -> GlucoseDisplayTier {
        if isUrgent(quantity) {
            return .urgent
        }
        let value = quantity.doubleValue(for: .milligramsPerDeciliter)
        return value < low || value > high ? .outOfRange : .inRange
    }
}

extension LoopSettings {
    public func glucoseDisplayTier(for quantity: LoopQuantity) -> GlucoseDisplayTier {
        glucoseDisplayRange.tier(for: quantity)
    }

    /// Tier for a predicted value, which is judged against the correction range rather than the display
    /// range: green means Loop expects to land in target. The urgent thresholds still apply.
    /// - Parameter correctionRange: the correction range in effect, with any active preset applied
    ///   (presets live in the app's `TemporaryPresetsManager`, not in these settings).
    public func glucoseDisplayTier(forPredicted quantity: LoopQuantity, at date: Date, correctionRange: GlucoseRangeSchedule?) -> GlucoseDisplayTier {
        if glucoseDisplayRange.isUrgent(quantity) {
            return .urgent
        }

        guard let targetRange = correctionRange?.quantityRange(at: date) else {
            return glucoseDisplayTier(for: quantity)
        }

        return targetRange.contains(quantity) ? .inRange : .outOfRange
    }
}
