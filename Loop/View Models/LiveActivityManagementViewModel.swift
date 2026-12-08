//
//  LiveActivityManagementViewModel.swift
//  Loop
//
//  Created by Bastiaan Verhaar on 12/09/2024.
//  Copyright © 2024 LoopKit Authors. All rights reserved.
//

import Foundation
import LoopCore

class LiveActivityManagementViewModel : ObservableObject {
    @Published var enabled: Bool
    @Published var mode: LiveActivityMode
    @Published var isEditingMode: Bool = false
    @Published var addPredictiveLine: Bool

    init() {
        let liveActivitySettings = UserDefaults.standard.liveActivity ?? LiveActivitySettings()

        self.enabled = liveActivitySettings.enabled
        self.mode = liveActivitySettings.mode
        self.addPredictiveLine = liveActivitySettings.addPredictiveLine
    }
}
