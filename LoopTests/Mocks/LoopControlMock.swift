//
//  LoopControlMock.swift
//  LoopTests
//
//  Created by Pete Schwamb on 11/30/23.
//  Copyright © 2023 LoopKit Authors. All rights reserved.
//

import XCTest
import Foundation
import LoopKit
@testable import Loop
@testable import LoopCore


class LoopControlMock: LoopControl {
    var automatedTreatmentState: AutomatedTreatmentState?
    
    var lastLoopCompleted: Date?

    var lastCancelActiveTempBasalReason: CancelActiveTempBasalReason?

    var cancelExpectation: XCTestExpectation?

    func cancelActiveTempBasal(for reason: CancelActiveTempBasalReason) async {
        lastCancelActiveTempBasalReason = reason
        cancelExpectation?.fulfill()
    }    

    var urgency: AutomaticDoseUrgency = .noDose

    /// One entry per cycle: whether it was allowed to enact a dose.
    var loops: [Bool] = []

    func loop(enactingAutomaticDose: Bool, podCommunicationFailed: Bool) async {
        loops.append(enactingAutomaticDose)
    }

    func loopDisplayOnlyReusingUrgencyPass(podCommunicationFailed: Bool) async {
        loops.append(false)
    }

    func automaticDoseUrgency() async -> AutomaticDoseUrgency {
        urgency
    }

}
