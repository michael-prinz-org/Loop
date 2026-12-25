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
        case insulinEffectNotificationSettings = "com.loopkit.Loop.insulinEffectNotificationSettings"
        case lastInsulinEffectNotification = "com.loopkit.Loop.lastInsulinEffectNotification"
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

    var insulinEffectNotificationSettings: InsulinEffectNotificationSettings {
        get {
            guard let data = self.data(forKey: Key.insulinEffectNotificationSettings.rawValue) else {
                return InsulinEffectNotificationSettings()
            }
            return (try? JSONDecoder().decode(InsulinEffectNotificationSettings.self, from: data)) ?? InsulinEffectNotificationSettings()
        }
        set {
            do {
                set(try JSONEncoder().encode(newValue), forKey: Key.insulinEffectNotificationSettings.rawValue)
            } catch {
                assertionFailure("Unable to encode insulin effect notification settings")
            }
        }
    }

    /// Kept over a restart, so the pause between notifications holds.
    var lastInsulinEffectNotification: InsulinEffectNotifier.SentNotification? {
        get {
            data(forKey: Key.lastInsulinEffectNotification.rawValue).flatMap {
                try? JSONDecoder().decode(InsulinEffectNotifier.SentNotification.self, from: $0)
            }
        }
        set {
            set(newValue.flatMap { try? JSONEncoder().encode($0) }, forKey: Key.lastInsulinEffectNotification.rawValue)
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
