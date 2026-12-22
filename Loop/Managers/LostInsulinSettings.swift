//
//  LostInsulinSettings.swift
//  Loop
//
//  When lost insulin is notified about, and when Loop books it on its own. Kept apart from the insulin
//  effect monitor's settings: nothing in here changes what the monitor shows.
//

import Foundation
import LoopAlgorithm
import LoopCore
import LoopKit

struct LostInsulinSettings: Equatable {
    /// Notify when insulin seems lost and booking is left to the user.
    var notificationsEnabled = true
    /// The lowest level that is notified about. Below it the estimate is only on the screen.
    var notificationLevel: InsulinEffectLevel = .watch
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
    var automaticBookingMinimumGlucose = LoopQuantity(unit: .milligramsPerDeciliter, doubleValue: 140)
}

/// Stored as plain numbers in fixed units. The keys are those the settings had among the monitor's.
extension LostInsulinSettings: Codable {
    private enum CodingKeys: String, CodingKey {
        case notificationsEnabled = "lostInsulinNotificationsEnabled"
        case notificationLevel = "lostInsulinNotificationLevel"
        case automaticBookingEnabled
        case automaticBookingNotificationsEnabled
        case automaticBookingMaximumPerBooking
        case automaticBookingMaximumPerPeriod
        case automaticBookingPeriod = "automaticBookingPeriodMinutes"
        case automaticBookingMinimumInterval = "automaticBookingMinimumIntervalMinutes"
        case automaticBookingMinimumGlucose
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let defaults = LostInsulinSettings()
        func quantity(_ key: CodingKeys, _ unit: LoopUnit, _ defaultValue: LoopQuantity) throws -> LoopQuantity {
            try container.decodeIfPresent(Double.self, forKey: key).map { LoopQuantity(unit: unit, doubleValue: $0) } ?? defaultValue
        }
        self.init(
            notificationsEnabled: try container.decodeIfPresent(Bool.self, forKey: .notificationsEnabled) ?? defaults.notificationsEnabled,
            notificationLevel: try container.decodeIfPresent(InsulinEffectLevel.self, forKey: .notificationLevel) ?? defaults.notificationLevel,
            automaticBookingEnabled: try container.decodeIfPresent(Bool.self, forKey: .automaticBookingEnabled) ?? defaults.automaticBookingEnabled,
            automaticBookingNotificationsEnabled: try container.decodeIfPresent(Bool.self, forKey: .automaticBookingNotificationsEnabled) ?? defaults.automaticBookingNotificationsEnabled,
            automaticBookingMaximumPerBooking: try quantity(.automaticBookingMaximumPerBooking, .internationalUnit, defaults.automaticBookingMaximumPerBooking),
            automaticBookingMaximumPerPeriod: try quantity(.automaticBookingMaximumPerPeriod, .internationalUnit, defaults.automaticBookingMaximumPerPeriod),
            automaticBookingPeriod: try quantity(.automaticBookingPeriod, .minute, defaults.automaticBookingPeriod),
            automaticBookingMinimumInterval: try quantity(.automaticBookingMinimumInterval, .minute, defaults.automaticBookingMinimumInterval),
            automaticBookingMinimumGlucose: try quantity(.automaticBookingMinimumGlucose, .milligramsPerDeciliter, defaults.automaticBookingMinimumGlucose)
        )
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(notificationsEnabled, forKey: .notificationsEnabled)
        try container.encode(notificationLevel, forKey: .notificationLevel)
        try container.encode(automaticBookingEnabled, forKey: .automaticBookingEnabled)
        try container.encode(automaticBookingNotificationsEnabled, forKey: .automaticBookingNotificationsEnabled)
        try container.encode(automaticBookingMaximumPerBooking.doubleValue(for: .internationalUnit), forKey: .automaticBookingMaximumPerBooking)
        try container.encode(automaticBookingMaximumPerPeriod.doubleValue(for: .internationalUnit), forKey: .automaticBookingMaximumPerPeriod)
        try container.encode(automaticBookingPeriod.doubleValue(for: .minute), forKey: .automaticBookingPeriod)
        try container.encode(automaticBookingMinimumInterval.doubleValue(for: .minute), forKey: .automaticBookingMinimumInterval)
        try container.encode(automaticBookingMinimumGlucose.doubleValue(for: .milligramsPerDeciliter), forKey: .automaticBookingMinimumGlucose)
    }
}

extension LostInsulinSettings {
    /// From the insulin effect monitor's stored settings, where earlier versions kept these. Nil when unreadable.
    ///
    /// Everything is taken over but a booking glucose of 180 mg/dL: that was the default, was stored along with any
    /// other change, and gives way to the new default.
    init?(monitorSettingsData data: Data) {
        guard var settings = try? JSONDecoder().decode(LostInsulinSettings.self, from: data) else { return nil }
        if settings.automaticBookingMinimumGlucose.doubleValue(for: .milligramsPerDeciliter) == 180 {
            settings.automaticBookingMinimumGlucose = LostInsulinSettings().automaticBookingMinimumGlucose
        }
        self = settings
    }
}
