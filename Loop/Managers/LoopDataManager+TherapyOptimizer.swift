//
//  LoopDataManager+TherapyOptimizer.swift
//  Loop
//
//  The therapy optimizer's input, computed with LoopAlgorithm like the status screen's history.
//

import Foundation
import LoopAlgorithm
import LoopCore
import LoopKit

/// The live schedules the optimizer compares its calculated values with.
struct TherapyOptimizerSchedules {
    let basal: BasalRateSchedule
    let sensitivity: InsulinSensitivitySchedule
    let carbRatio: CarbRatioSchedule
}

/// Loop's records and derived effects for one processing range, starting at its lookback.
struct TherapyOptimizerChunkData {
    let glucose: [StoredGlucoseSample]
    /// Insulin effect net of the scheduled basal, mg/dL, cumulative.
    let insulinEffects: [LoopKit.GlucoseEffect]
    let counteraction: [LoopKit.GlucoseEffectVelocity]
    /// Normalized doses; temp basals and suspends carry the scheduled basal rate they ran against.
    let doses: [DoseEntry]
    /// Insulin on board net of the scheduled basal.
    let netInsulinOnBoard: [LoopKit.InsulinValue]
    let carbsOnBoard: [LoopKit.CarbValue]
    /// Carb entries that start in the range.
    let carbEntries: [StoredCarbEntry]
    /// The insulin sensitivities the insulin effects were calculated with.
    let sensitivities: [LoopKit.AbsoluteScheduleValue<LoopQuantity>]
    /// All overrides touching the range or the doses before it, deleted ones included.
    let overrides: [TemporaryScheduleOverride]
}

@MainActor
protocol TherapyOptimizerDataSource: AnyObject {
    func therapyOptimizerSchedules() -> TherapyOptimizerSchedules?
    func therapyOptimizerData(start: Date, end: Date) async throws -> TherapyOptimizerChunkData
}

extension LoopDataManager: TherapyOptimizerDataSource {
    func therapyOptimizerSchedules() -> TherapyOptimizerSchedules? {
        let settings = settingsProvider.settings
        guard let basal = settings.basalRateSchedule,
              let sensitivity = settings.insulinSensitivitySchedule,
              let carbRatio = settings.carbRatioSchedule
        else {
            return nil
        }
        return TherapyOptimizerSchedules(basal: basal, sensitivity: sensitivity, carbRatio: carbRatio)
    }

    /// Insulin effects use the scheduled insulin sensitivity (with overrides), not a dynamic one, as the
    /// optimizer estimates the schedule itself. Reads only stored data; no pod communication.
    func therapyOptimizerData(start: Date, end: Date) async throws -> TherapyOptimizerChunkData {
        var dosesStart = start.addingTimeInterval(-InsulinMath.defaultInsulinActivityDuration)
        let doses = try await doseStore.getNormalizedDoseEntries(start: dosesStart, end: end)
        dosesStart = doses.map { $0.startDate }.min() ?? dosesStart

        let carbEntriesStart = start.addingTimeInterval(-CarbMath.maximumAbsorptionTimeInterval)
        let carbEntries = try await carbStore.getCarbEntries(start: carbEntriesStart, end: end)
        let glucose = try await glucoseStore.getGlucoseSamples(start: start, end: end)

        let historyStart = min(dosesStart, carbEntriesStart)
        let basal = try await settingsProvider.getBasalHistory(startDate: historyStart, endDate: end)
        let sensitivity = try await settingsProvider.getInsulinSensitivityHistory(startDate: historyStart, endDate: end)
        let carbRatio = try await settingsProvider.getCarbRatioHistory(startDate: historyStart, endDate: end)
        let overrides = temporaryPresetsManager.presetHistory.getOverrideHistory(startDate: historyStart, endDate: end)

        guard !basal.isEmpty else {
            throw LoopError.configurationError(.basalRateSchedule)
        }
        guard !sensitivity.isEmpty else {
            throw LoopError.configurationError(.insulinSensitivitySchedule)
        }
        guard !carbRatio.isEmpty else {
            throw LoopError.configurationError(.carbRatioSchedule)
        }
        // Doses are stamped with the same basal the insulin effects are net of.
        let basalHistoryWithOverrides = overrides.applyBasal(over: basal)
        let basalWithOverrides = basalHistoryWithOverrides.algorithmSchedule()
        let sensitivityHistoryWithOverrides = overrides.applySensitivity(over: sensitivity)
        let sensitivityWithOverrides = sensitivityHistoryWithOverrides.algorithmMgdlSchedule()
        let carbRatioWithOverrides = overrides.applyCarbRatio(over: carbRatio).algorithmSchedule()

        // Sorted as annotated() can emit segments out of order for overlapping doses (see getHistoricalChartsData).
        let annotatedDoses = doses
            .map { $0.simpleDose(with: insulinModel(for: $0.insulinType)) }
            .annotated(with: basalWithOverrides)
            .sorted { $0.startDate < $1.startDate }

        let insulinEffects = annotatedDoses.glucoseEffectsMidAbsorptionISF(
            insulinSensitivityHistoryMgdlPerUnit: sensitivityWithOverrides,
            from: start.dateFlooredToTimeInterval(GlucoseMath.defaultDelta),
            to: end)
        let counteraction = glucose.counteractionEffects(to: insulinEffects)

        let carbStatus = carbEntries.map(
            to: counteraction,
            carbRatio: carbRatioWithOverrides,
            insulinSensitivityMgdlPerUnit: sensitivityWithOverrides
        )
        let carbsOnBoard = carbStatus.dynamicCarbsOnBoard(from: start, to: end, absorptionModel: carbAbsorptionModel.model)
        let netInsulinOnBoard = annotatedDoses.insulinOnBoardTimeline(from: start, to: end)

        return TherapyOptimizerChunkData(
            glucose: glucose,
            insulinEffects: insulinEffects.map(\.loopKit),
            counteraction: counteraction.map(\.loopKit),
            doses: doses.withScheduledBasalRates(from: basalHistoryWithOverrides),
            netInsulinOnBoard: netInsulinOnBoard.map(\.loopKit),
            carbsOnBoard: carbsOnBoard.map(\.loopKit),
            carbEntries: carbEntries.filter { $0.startDate >= start },
            sensitivities: sensitivityHistoryWithOverrides,
            overrides: overrides
        )
    }
}
