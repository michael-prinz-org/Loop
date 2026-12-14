//
//  SavedTherapyProfile.swift
//  Loop
//
//  Copyright © 2026 LoopKit Authors. All rights reserved.
//

import Foundation
import LoopKit

/// A named set of basal rates, carb ratios, insulin sensitivities and delivery limits, kept in Loop's own store.
/// Separate from LoopKit's `TherapyProfile`, which has no delivery limits.
struct SavedTherapyProfile: Codable, Identifiable, Equatable {
    var id = UUID()
    var name: String
    var basalRateSchedule: BasalRateSchedule
    var carbRatioSchedule: CarbRatioSchedule
    var insulinSensitivitySchedule: InsulinSensitivitySchedule
    /// Optional so profiles saved before these fields existed still decode.
    var isStandard: Bool?
    var maximumBasalRatePerHour: Double?
    var maximumBolus: Double?
    /// Concentration (units per mL, e.g. 200) of profiles saved while Loop supported U200; nil means U100.
    /// Loop no longer converts between concentrations, so such a profile cannot be activated.
    var insulinConcentration: Int?

    /// Cached active profile; the outer nil means not loaded since the profiles last changed.
    static let activeProfileSnapshot = Locked<SavedTherapyProfile??>(nil)
}

enum SavedTherapyProfileError: LocalizedError {
    case basalRateAboveMaximum(Double)
    case invalidSchedule
    /// The profile was made for concentrated insulin (1: label, e.g. U200).
    case concentratedInsulin(String)

    var errorDescription: String? {
        switch self {
        case .basalRateAboveMaximum(let maximum):
            return String(format: NSLocalizedString("This profile contains a basal rate above your maximum basal rate of %.2f U/hr. Edit the profile or raise the maximum basal rate first.", comment: "Error when activating a therapy profile whose basal rates exceed the maximum basal rate (1: maximum basal rate)"), maximum)
        case .invalidSchedule:
            return NSLocalizedString("The schedule is invalid.", comment: "Error when a therapy profile schedule cannot be created")
        case .concentratedInsulin(let label):
            return String(format: NSLocalizedString("This profile was made for %@ insulin. Loop no longer supports concentrated insulin, so it cannot be activated.", comment: "Error when activating a therapy profile saved for concentrated insulin (1: insulin label, e.g. U200)"), label)
        }
    }
}

extension SavedTherapyProfile {
    var isStandardProfile: Bool {
        isStandard == true
    }

    var isConcentrated: Bool {
        (insulinConcentration ?? 100) != 100
    }

    /// e.g. "U200"; nil for U100.
    var concentrationLabel: String? {
        isConcentrated ? "U\(insulinConcentration ?? 100)" : nil
    }

    var displayName: String {
        concentrationLabel.map { "\(name) (\($0))" } ?? name
    }

    init?(name: String, settings: TherapySettings, isStandard: Bool? = nil) {
        guard let basalRates = settings.basalRateSchedule,
              let carbRatios = settings.carbRatioSchedule,
              let sensitivities = settings.insulinSensitivitySchedule else {
            return nil
        }
        self.init(
            name: name,
            basalRateSchedule: basalRates,
            carbRatioSchedule: carbRatios,
            insulinSensitivitySchedule: sensitivities,
            isStandard: isStandard,
            maximumBasalRatePerHour: settings.maximumBasalRatePerHour,
            maximumBolus: settings.maximumBolus
        )
    }

    /// Copies everything a profile holds into `settings`; missing delivery limits leave the current ones in place.
    func write(into settings: inout TherapySettings) {
        settings.basalRateSchedule = basalRateSchedule
        settings.carbRatioSchedule = carbRatioSchedule
        settings.insulinSensitivitySchedule = insulinSensitivitySchedule
        if let maximumBasalRatePerHour = maximumBasalRatePerHour {
            settings.maximumBasalRatePerHour = maximumBasalRatePerHour
        }
        if let maximumBolus = maximumBolus {
            settings.maximumBolus = maximumBolus
        }
    }

    mutating func read(from settings: TherapySettings) {
        if let basalRates = settings.basalRateSchedule {
            basalRateSchedule = basalRates
        }
        if let carbRatios = settings.carbRatioSchedule {
            carbRatioSchedule = carbRatios
        }
        if let sensitivities = settings.insulinSensitivitySchedule {
            insulinSensitivitySchedule = sensitivities
        }
        maximumBasalRatePerHour = settings.maximumBasalRatePerHour ?? maximumBasalRatePerHour
        maximumBolus = settings.maximumBolus ?? maximumBolus
    }

    /// A new, unsaved profile with the same values; never Standard.
    func copy(named name: String) -> SavedTherapyProfile {
        SavedTherapyProfile(
            name: name,
            basalRateSchedule: basalRateSchedule,
            carbRatioSchedule: carbRatioSchedule,
            insulinSensitivitySchedule: insulinSensitivitySchedule,
            maximumBasalRatePerHour: maximumBasalRatePerHour,
            maximumBolus: maximumBolus,
            insulinConcentration: insulinConcentration
        )
    }

    /// Returns the stored Standard profile, creating it from `settings` the first time.
    @discardableResult
    static func ensureStandard(from settings: TherapySettings) -> SavedTherapyProfile? {
        var profiles = UserDefaults.standard.savedTherapyProfiles
        defer {
            migrateActiveProfileIfNeeded(liveSettings: settings)
        }
        if let index = profiles.firstIndex(where: { $0.isStandardProfile }) {
            // Standard profiles saved before delivery limits were part of profiles take the current ones once.
            if profiles[index].maximumBasalRatePerHour == nil || profiles[index].maximumBolus == nil {
                profiles[index].maximumBasalRatePerHour = profiles[index].maximumBasalRatePerHour ?? settings.maximumBasalRatePerHour
                profiles[index].maximumBolus = profiles[index].maximumBolus ?? settings.maximumBolus
                UserDefaults.standard.savedTherapyProfiles = profiles
            }
            return profiles[index]
        }
        guard let standard = SavedTherapyProfile(
            name: NSLocalizedString("Standard", comment: "Name of the protected standard therapy profile"),
            settings: settings,
            isStandard: true
        ) else {
            return nil
        }
        profiles.insert(standard, at: 0)
        UserDefaults.standard.savedTherapyProfiles = profiles
        return standard
    }

    /// The single active profile; Standard when nothing else has been activated.
    static func activeProfile() -> SavedTherapyProfile? {
        activeProfileSnapshot.mutate { snapshot in
            guard snapshot == nil else { return }
            snapshot = .some(loadActiveProfile())
        } ?? nil
    }

    private static func loadActiveProfile() -> SavedTherapyProfile? {
        let profiles = UserDefaults.standard.savedTherapyProfiles
        if let id = UserDefaults.standard.activeSavedTherapyProfileID, let active = profiles.first(where: { $0.id == id }) {
            return active
        }
        return profiles.first { $0.isStandardProfile }
    }

    /// Before the active profile was stored, it was whichever profile equalled Loop's settings; carry that over once so
    /// Therapy Settings never treats Standard as active while Loop (and the pod) still run another profile.
    private static func migrateActiveProfileIfNeeded(liveSettings: TherapySettings) {
        guard UserDefaults.standard.activeSavedTherapyProfileID == nil else { return }
        let profiles = UserDefaults.standard.savedTherapyProfiles
        let isLive: (SavedTherapyProfile) -> Bool = {
            $0.basalRateSchedule == liveSettings.basalRateSchedule
                && $0.carbRatioSchedule == liveSettings.carbRatioSchedule
                && $0.insulinSensitivitySchedule == liveSettings.insulinSensitivitySchedule
        }
        let active = profiles.first { $0.isStandardProfile && isLive($0) } ?? profiles.first(where: isLive) ?? profiles.first { $0.isStandardProfile }
        UserDefaults.standard.activeSavedTherapyProfileID = active?.id
    }
}
