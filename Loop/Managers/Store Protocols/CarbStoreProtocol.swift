//
//  CarbStoreProtocol.swift
//  Loop
//
//  Created by Anna Quinlan on 8/17/20.
//  Copyright © 2020 LoopKit Authors. All rights reserved.
//

import LoopKit
import HealthKit

protocol CarbStoreProtocol: AnyObject {
    
    var preferredUnit: HKUnit! { get }
    
    var delegate: CarbStoreDelegate? { get set }
    
    // MARK: Settings
    var carbRatioSchedule: CarbRatioSchedule? { get set }
    
    var insulinSensitivitySchedule: InsulinSensitivitySchedule? { get set }
    
    var insulinSensitivityScheduleApplyingOverrideHistory: InsulinSensitivitySchedule? { get }
    
    var carbRatioScheduleApplyingOverrideHistory: CarbRatioSchedule? { get }

    var insulinSensitivityAtEntryStart: ((Date) -> HKQuantity?)? { get set }

    var insulinSensitivityForFutureAbsorption: (date: Date, quantity: HKQuantity)? { get set }
    
    var maximumAbsorptionTimeInterval: TimeInterval { get }
    
    var delta: TimeInterval { get }
    
    var defaultAbsorptionTimes: CarbStore.DefaultAbsorptionTimes { get }
    
    // MARK: Data Management
    func replaceCarbEntry(_ oldEntry: StoredCarbEntry, withEntry newEntry: NewCarbEntry, completion: @escaping (_ result: CarbStoreResult<StoredCarbEntry>) -> Void)
    
    func addCarbEntry(_ entry: NewCarbEntry, completion: @escaping (_ result: CarbStoreResult<StoredCarbEntry>) -> Void)
    
    func getCarbStatus(start: Date, end: Date?, effectVelocities: [GlucoseEffectVelocity]?, completion: @escaping (_ result: CarbStoreResult<[CarbStatus<StoredCarbEntry>]>) -> Void)

    func getCarbStatus(start: Date, end: Date?, effectVelocities: [GlucoseEffectVelocity]?, usingScheduledInsulinSensitivity: Bool, completion: @escaping (_ result: CarbStoreResult<[CarbStatus<StoredCarbEntry>]>) -> Void)
    
    func generateDiagnosticReport(_ completion: @escaping (_ report: String) -> Void)
    
    // MARK: COB & Effect Generation
    func getGlucoseEffects(start: Date, end: Date?, effectVelocities: [GlucoseEffectVelocity], completion: @escaping(_ result: CarbStoreResult<(entries: [StoredCarbEntry], effects: [GlucoseEffect])>) -> Void)
    
    func glucoseEffects<Sample: CarbEntry>(of samples: [Sample], startingAt start: Date, endingAt end: Date?, effectVelocities: [GlucoseEffectVelocity]) throws -> [GlucoseEffect]

    func glucoseEffects<Sample: CarbEntry>(of samples: [Sample], startingAt start: Date, endingAt end: Date?, effectVelocities: [GlucoseEffectVelocity], usingScheduledInsulinSensitivity: Bool, insulinSensitivityAtEntryStart: ((Date) -> HKQuantity?)?, insulinSensitivityForFutureAbsorption: (date: Date, quantity: HKQuantity)?) throws -> [GlucoseEffect]
    
    func getCarbsOnBoardValues(start: Date, end: Date?, effectVelocities: [GlucoseEffectVelocity]?, completion: @escaping (_ result: CarbStoreResult<[CarbValue]>) -> Void)

    func getCarbsOnBoardValues(start: Date, end: Date?, effectVelocities: [GlucoseEffectVelocity]?, usingScheduledInsulinSensitivity: Bool, completion: @escaping (_ result: CarbStoreResult<[CarbValue]>) -> Void)
    
    func carbsOnBoard(at date: Date, effectVelocities: [GlucoseEffectVelocity]?, completion: @escaping (_ result: CarbStoreResult<CarbValue>) -> Void)
    
    func getTotalCarbs(since start: Date, completion: @escaping (_ result: CarbStoreResult<CarbValue>) -> Void)
    
    func deleteCarbEntry(_ entry: StoredCarbEntry, completion: @escaping (_ result: CarbStoreResult<Bool>) -> Void)
}

extension CarbStoreProtocol {
    /// For stores without per-call insulin sensitivity (test mocks); CarbStore implements it.
    func glucoseEffects<Sample: CarbEntry>(of samples: [Sample], startingAt start: Date, endingAt end: Date?, effectVelocities: [GlucoseEffectVelocity], usingScheduledInsulinSensitivity: Bool, insulinSensitivityAtEntryStart: ((Date) -> HKQuantity?)?, insulinSensitivityForFutureAbsorption: (date: Date, quantity: HKQuantity)?) throws -> [GlucoseEffect] {
        try glucoseEffects(of: samples, startingAt: start, endingAt: end, effectVelocities: effectVelocities)
    }
}

extension CarbStore: CarbStoreProtocol { }
