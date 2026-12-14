//
//  PodStatus.swift
//  Loop
//
//  Copyright © 2026 LoopKit Authors. All rights reserved.
//

import Foundation

/// What Loop knows about the pod, read from the pump manager's raw state.
struct PodStatus: Equatable {
    /// nil for pumps without a pod concept or when the pump state is unknown.
    var isActive: Bool?
    var activatedAt: Date?
    /// OmnipodKit's pod wake-up tracking; nil for other pumps.
    var wakeUpCount: Int?
    var lastWakeUpDate: Date?

    static let unknown = PodStatus(isActive: nil, activatedAt: nil)

    init(isActive: Bool?, activatedAt: Date?, wakeUpCount: Int? = nil, lastWakeUpDate: Date? = nil) {
        self.isActive = isActive
        self.activatedAt = activatedAt
        self.wakeUpCount = wakeUpCount
        self.lastWakeUpDate = lastWakeUpDate
    }

    init(rawPumpManager: [String: Any]?) {
        let state = rawPumpManager?["state"] as? [String: Any]
        let isActive = Self.podActive(rawPumpManager: rawPumpManager)
        let podState = isActive == true ? state?["podState"] as? [String: Any] : nil
        self.init(
            isActive: isActive,
            activatedAt: podState?["activatedAt"] as? Date,
            wakeUpCount: state?["podWakeUpCount"] as? Int,
            lastWakeUpDate: state?["lastPodWakeUpDate"] as? Date
        )
    }

    /// Reads Loop's raw pump manager value: false without pump or pod, nil for pumps without a pod concept.
    static func podActive(rawPumpManager: [String: Any]?) -> Bool? {
        guard let rawPumpManager = rawPumpManager else { return false }
        // OmnipodKit's plugin identifier
        guard rawPumpManager["managerIdentifier"] as? String == "Omni" else { return nil }
        return (rawPumpManager["state"] as? [String: Any])?["podState"] != nil
    }
}
