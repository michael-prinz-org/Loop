//
//  UserDefaults+Loop.swift
//  Loop
//
//  Copyright © 2018 LoopKit Authors. All rights reserved.
//

import Foundation
import LoopKit


extension UserDefaults {
    private enum Key: String {
        case legacyPumpManagerState = "com.loopkit.Loop.PumpManagerState"
        case legacyCGMManagerState = "com.loopkit.Loop.CGMManagerState"
        case legacyServicesState = "com.loopkit.Loop.ServicesState"
        case loopNotRunningNotifications = "com.loopkit.Loop.loopNotRunningNotifications"
        case inFlightAutomaticDose = "com.loopkit.Loop.inFlightAutomaticDose"
        case favoriteFoods = "com.loopkit.Loop.favoriteFoods"
        /// The fork's own therapy profiles, removed; only cleared at launch.
        case removedTherapyProfiles = "com.loopkit.Loop.therapyProfiles"
        case removedActiveTherapyProfileID = "com.loopkit.Loop.activeTherapyProfileID"
        case insulinEffectMonitorSettings = "com.loopkit.Loop.insulinEffectMonitorSettings"
        case lostInsulinSettings = "com.loopkit.Loop.lostInsulinSettings"
        case lostInsulinEntries = "com.loopkit.Loop.lostInsulinEntries"
        case deletedLostInsulinBookings = "com.loopkit.Loop.deletedLostInsulinBookings"
        case lastLostInsulinNotification = "com.loopkit.Loop.lastLostInsulinNotification"
        case statusChartTimeWindow = "com.loopkit.Loop.statusChartTimeWindow"
        case automationHistory = "com.loopkit.Loop.automationHistory"
        case showsActivityPresets = "com.loopkit.Loop.showsActivityPresets"
        case sharesExerciseData = "com.loopkit.Loop.sharesExerciseData"
        case versionHistory = "com.loopkit.Loop.versionHistory"
    }

    /// The hours the status screen's glucose and insulin delivery charts show, as last chosen.
    var statusChartTimeWindow: StatusChartTimeWindow {
        get { string(forKey: Key.statusChartTimeWindow.rawValue).flatMap(StatusChartTimeWindow.init(rawValue:)) ?? .standard }
        set { set(newValue.rawValue, forKey: Key.statusChartTimeWindow.rawValue) }
    }

    /// Newest first: "<first launch, ISO 8601> <build description>".
    var versionHistory: [String] {
        return stringArray(forKey: Key.versionHistory.rawValue) ?? []
    }

    func recordLaunchedVersion(_ build: String, at date: Date = Date(), limit: Int = 10) {
        var history = versionHistory
        if let newest = history.first, newest.split(separator: " ", maxSplits: 1).last.map(String.init) == build {
            return
        }
        history.insert("\(ISO8601DateFormatter().string(from: date)) \(build)", at: 0)
        set(Array(history.prefix(limit)), forKey: Key.versionHistory.rawValue)
    }

    var legacyPumpManagerRawValue: PumpManager.RawValue? {
        get {
            return dictionary(forKey: Key.legacyPumpManagerState.rawValue)
        }
    }
    func clearLegacyPumpManagerRawValue() {
        set(nil, forKey: Key.legacyPumpManagerState.rawValue)
    }


    var legacyCGMManagerRawValue: CGMManager.RawValue? {
        get {
            return dictionary(forKey: Key.legacyCGMManagerState.rawValue)
        }
    }

    func clearLegacyCGMManagerRawValue() {
        set(nil, forKey: Key.legacyCGMManagerState.rawValue)
    }

    var legacyServicesState: [Service.RawStateValue] {
        get {
            return array(forKey: Key.legacyServicesState.rawValue) as? [[String: Any]] ?? []
        }
    }

    func clearLegacyServicesState() {
        set(nil, forKey: Key.legacyServicesState.rawValue)
    }

    var inFlightAutomaticDose: AutomaticDoseRecommendation? {
        get {
            let decoder = JSONDecoder()
            guard let data = object(forKey: Key.inFlightAutomaticDose.rawValue) as? Data else {
                return nil
            }
            return try? decoder.decode(AutomaticDoseRecommendation.self, from: data)
        }
        set {
            do {
                if let newValue = newValue {
                    let encoder = JSONEncoder()
                    let data = try encoder.encode(newValue)
                    set(data, forKey: Key.inFlightAutomaticDose.rawValue)
                } else {
                    set(nil, forKey: Key.inFlightAutomaticDose.rawValue)
                }
            } catch {
                assertionFailure("Unable to encode AutomaticDoseRecommendation")
            }
        }
    }

    var loopNotRunningNotifications: [StoredLoopNotRunningNotification] {
        get {
            let decoder = JSONDecoder()
            guard let data = object(forKey: Key.loopNotRunningNotifications.rawValue) as? Data else {
                return []
            }
            return (try? decoder.decode([StoredLoopNotRunningNotification].self, from: data)) ?? []
        }
        set {
            do {
                let encoder = JSONEncoder()
                let data = try encoder.encode(newValue)
                set(data, forKey: Key.loopNotRunningNotifications.rawValue)
            } catch {
                assertionFailure("Unable to encode Loop not running notification")
            }
        }
    }
    
    var favoriteFoods: [StoredFavoriteFood] {
        get {
            let decoder = JSONDecoder()
            guard let data = object(forKey: Key.favoriteFoods.rawValue) as? Data else {
                return []
            }
            return (try? decoder.decode([StoredFavoriteFood].self, from: data)) ?? []
        }
        set {
            do {
                let encoder = JSONEncoder()
                let data = try encoder.encode(newValue)
                set(data, forKey: Key.favoriteFoods.rawValue)
            } catch {
                assertionFailure("Unable to encode stored favorite foods")
            }
        }
    }

    var automationHistory: [AutomationHistoryEntry] {
        get {
            let decoder = JSONDecoder()
            guard let data = object(forKey: Key.automationHistory.rawValue) as? Data else {
                return []
            }
            return (try? decoder.decode([AutomationHistoryEntry].self, from: data)) ?? []
        }
        set {
            do {
                let encoder = JSONEncoder()
                let data = try encoder.encode(newValue)
                set(data, forKey: Key.automationHistory.rawValue)
            } catch {
                assertionFailure("Unable to encode automation history")
            }
        }
    }

    /// Deletes the fork's own therapy profiles, which are gone; the live therapy settings are left as they are.
    func clearRemovedTherapyProfiles() {
        removeObject(forKey: Key.removedTherapyProfiles.rawValue)
        removeObject(forKey: Key.removedActiveTherapyProfileID.rawValue)
    }

    var insulinEffectMonitorSettings: InsulinEffectMonitorSettings {
        get {
            guard let data = object(forKey: Key.insulinEffectMonitorSettings.rawValue) as? Data else {
                return InsulinEffectMonitorSettings()
            }
            return (try? JSONDecoder().decode(InsulinEffectMonitorSettings.self, from: data)) ?? InsulinEffectMonitorSettings()
        }
        set {
            do {
                let data = try JSONEncoder().encode(newValue)
                set(data, forKey: Key.insulinEffectMonitorSettings.rawValue)
            } catch {
                assertionFailure("Unable to encode insulin effect monitor settings")
            }
        }
    }

    /// Earlier versions kept these among the insulin effect monitor's settings. They are taken over the first time
    /// they are read, because the next change to the monitor's settings drops them there.
    var lostInsulinSettings: LostInsulinSettings {
        get {
            if let data = object(forKey: Key.lostInsulinSettings.rawValue) as? Data {
                return (try? JSONDecoder().decode(LostInsulinSettings.self, from: data)) ?? LostInsulinSettings()
            }
            guard let data = object(forKey: Key.insulinEffectMonitorSettings.rawValue) as? Data,
                  let settings = LostInsulinSettings(monitorSettingsData: data) else {
                return LostInsulinSettings()
            }
            self.lostInsulinSettings = settings
            return settings
        }
        set {
            do {
                let data = try JSONEncoder().encode(newValue)
                set(data, forKey: Key.lostInsulinSettings.rawValue)
            } catch {
                assertionFailure("Unable to encode lost insulin settings")
            }
        }
    }

    /// Insulin delivered that never arrived, booked from the insulin effect monitor (`LostInsulinStore`).
    var lostInsulinEntries: [LostInsulinEntry] {
        get {
            guard let data = object(forKey: Key.lostInsulinEntries.rawValue) as? Data else {
                return []
            }
            return (try? JSONDecoder().decode([LostInsulinEntry].self, from: data)) ?? []
        }
        set {
            do {
                let data = try JSONEncoder().encode(newValue)
                set(data, forKey: Key.lostInsulinEntries.rawValue)
            } catch {
                assertionFailure("Unable to encode lost insulin entries")
            }
        }
    }

    /// Automatic bookings the user deleted; they still count against the automatic booking's limits.
    var deletedLostInsulinBookings: [DeletedLostInsulinBooking] {
        get {
            guard let data = object(forKey: Key.deletedLostInsulinBookings.rawValue) as? Data else {
                return []
            }
            return (try? JSONDecoder().decode([DeletedLostInsulinBooking].self, from: data)) ?? []
        }
        set {
            do {
                let data = try JSONEncoder().encode(newValue)
                set(data, forKey: Key.deletedLostInsulinBookings.rawValue)
            } catch {
                assertionFailure("Unable to encode deleted lost insulin bookings")
            }
        }
    }

    /// When the user was last told that insulin seems lost, so a restart does not repeat it at once.
    var lastLostInsulinNotification: Date? {
        get {
            object(forKey: Key.lastLostInsulinNotification.rawValue) as? Date
        }
        set {
            set(newValue, forKey: Key.lastLostInsulinNotification.rawValue)
        }
    }

    var showsActivityPresets: Bool {
        get {
            object(forKey: Key.showsActivityPresets.rawValue) as? Bool ?? true
        }
        set {
            set(newValue, forKey: Key.showsActivityPresets.rawValue)
        }
    }

    var sharesExerciseData: Bool {
        get {
            bool(forKey: Key.sharesExerciseData.rawValue)
        }
        set {
            set(newValue, forKey: Key.sharesExerciseData.rawValue)
        }
    }
}
