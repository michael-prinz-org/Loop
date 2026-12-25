//
//  InsulinEffectNotifier.swift
//  Loop
//
//  Notifies when the insulin effect monitor warns. Display-only: nothing in here changes dosing.
//

import Foundation
import LoopAlgorithm
import LoopCore
import LoopKit
import LoopKitUI

struct InsulinEffectNotificationSettings: Codable, Equatable {
    enum Levels: String, Codable, CaseIterable {
        case off
        case attention
        case watchAndAttention
    }

    static let pauseOptions: [TimeInterval] = [.minutes(30), .minutes(60), .minutes(90), .minutes(120)]

    var levels = Levels.watchAndAttention
    /// The least time between two notifications, unless the level has risen since the last one.
    var pause: TimeInterval = .minutes(60)

    func includes(_ level: InsulinEffectLevel) -> Bool {
        switch levels {
        case .off: return false
        case .attention: return level >= .attention
        case .watchAndAttention: return level.isWarning
        }
    }
}

@MainActor
final class InsulinEffectNotifier {
    struct SentNotification: Codable, Equatable {
        var date: Date
        var level: InsulinEffectLevel
    }

    enum Action: Equatable {
        case send
        case withdraw
        case none
    }

    private let displayGlucosePreference: DisplayGlucosePreference

    init(displayGlucosePreference: DisplayGlucosePreference) {
        self.displayGlucosePreference = displayGlucosePreference
    }

    func handle(_ assessment: InsulinEffectAssessment) {
        let defaults = UserDefaults.standard
        let action = Self.action(
            for: assessment,
            isMonitorEnabled: defaults.insulinEffectMonitorSettings.isEnabled,
            settings: defaults.insulinEffectNotificationSettings,
            lastSent: defaults.lastInsulinEffectNotification
        )
        switch action {
        case .send:
            NotificationManager.sendInsulinEffectNotification(title: Self.title(for: assessment.level), body: body(for: assessment))
            defaults.lastInsulinEffectNotification = SentNotification(date: assessment.date, level: assessment.level)
        case .withdraw:
            NotificationManager.removeInsulinEffectNotification()
        case .none:
            break
        }
    }

    /// Withdrawing does not end the pause, so a level that keeps coming and going does not notify each time.
    nonisolated static func action(
        for assessment: InsulinEffectAssessment,
        isMonitorEnabled: Bool,
        settings: InsulinEffectNotificationSettings,
        lastSent: SentNotification?
    ) -> Action {
        // `level` is also normal while a warning has not held for two evaluations yet, so ask `signalLevel`.
        guard isMonitorEnabled, settings.levels != .off, assessment.signalLevel != .normal else {
            return .withdraw
        }
        guard settings.includes(assessment.level) else {
            return .none
        }
        // A last notification in the future (clock set back) does not hold up a new one.
        if let lastSent, assessment.level <= lastSent.level,
           (0..<settings.pause).contains(assessment.date.timeIntervalSince(lastSent.date)) {
            return .none
        }
        return .send
    }

    private static func title(for level: InsulinEffectLevel) -> String {
        level >= .attention
            ? NSLocalizedString("Insulin seems not to work", comment: "Title of the insulin effect notification, highest warning level")
            : NSLocalizedString("Glucose rises faster than expected", comment: "Title of the insulin effect notification, first warning level")
    }

    private func body(for assessment: InsulinEffectAssessment) -> String {
        let advice = assessment.level >= .attention
            ? NSLocalizedString("Check the pod, measure ketones if needed.", comment: "Advice in the insulin effect notification, highest warning level")
            : NSLocalizedString("Check carbs and pod.", comment: "Advice in the insulin effect notification, first warning level")
        guard let glucose = assessment.glucose, let insulinOnBoard = assessment.insulinOnBoard else {
            return advice
        }
        let insulinFormatter = QuantityFormatter(for: .internationalUnit)
        insulinFormatter.numberFormatter.maximumFractionDigits = 1
        let insulin = insulinFormatter.string(from: insulinOnBoard) ?? "–"

        var values = displayGlucosePreference.format(glucose)
        if let riseRate = assessment.riseRate {
            let sign = riseRate.doubleValue(for: .milligramsPerDeciliterPerMinute) >= 0 ? "+" : ""
            values += ", " + sign + InsulinEffectMonitorSettingsView.rateLabel(riseRate, unit: displayGlucosePreference.unit)
        }
        return String(
            format: NSLocalizedString("%1$@ with %2$@ of active insulin.", comment: "Values in the insulin effect notification (1: glucose and its rate of change, 2: insulin on board)"),
            values, insulin
        ) + " " + advice
    }
}
