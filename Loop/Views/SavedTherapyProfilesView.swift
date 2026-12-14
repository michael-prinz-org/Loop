//
//  SavedTherapyProfilesView.swift
//  Loop
//
//  Copyright © 2026 LoopKit Authors. All rights reserved.
//

import LoopCore
import LoopKit
import LoopKitUI
import SwiftUI

/// Owns the Therapy Settings view models for one visit of the screen, so the profiles screen and the
/// Therapy Settings screen share (and stay in sync through) the same instances.
struct TherapySettingsScreen: View {
    @EnvironmentObject private var displayGlucosePreference: DisplayGlucosePreference
    @StateObject private var bridge: StandardTherapySettingsBridge
    @Binding var glucoseDisplayRange: GlucoseDisplayRange

    init(glucoseDisplayRange: Binding<GlucoseDisplayRange>, makeBridge: @escaping () -> StandardTherapySettingsBridge) {
        _glucoseDisplayRange = glucoseDisplayRange
        _bridge = StateObject(wrappedValue: makeBridge())
    }

    var body: some View {
        TherapySettingsView(
            mode: .settings,
            viewModel: bridge.displayViewModel,
            headerContent: AnyView(activeProfileHeader),
            additionalContent: AnyView(GlucoseRangeCard(range: $glucoseDisplayRange).environmentObject(displayGlucosePreference))
        )
        .onAppear {
            bridge.reload()
        }
        .toolbar {
            ToolbarItemGroup(placement: .topBarTrailing) {
                NavigationLink(destination: SavedTherapyProfilesView(liveViewModel: bridge.liveViewModel)
                                .environmentObject(displayGlucosePreference)) {
                    Text(NSLocalizedString("Profiles", comment: "Button in Therapy Settings that opens the therapy profiles list"))
                }
                // The settings Loop doses with, not the Standard values shown while another profile is active.
                ShareLink(
                    item: TherapySettingsTextFormatter(glucoseUnit: displayGlucosePreference.unit).string(from: bridge.liveViewModel.therapySettings),
                    subject: Text(TherapySettingsTextFormatter.title)
                ) {
                    Label {
                        Text("Share Therapy Settings", comment: "Accessibility label for the therapy settings share button")
                    } icon: {
                        Image(systemName: "square.and.arrow.up")
                    }
                    .labelStyle(.iconOnly)
                }
            }
        }
    }

    private var activeProfileHeader: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(NSLocalizedString("Active Profile", comment: "Label of the active therapy profile in Therapy Settings"))
                    .font(.headline)
                Spacer()
                Text(bridge.activeProfileName ?? NSLocalizedString("Standard", comment: "Name of the protected standard therapy profile"))
                    .foregroundColor(bridge.isStandardActive ? .secondary : .orange)
            }
            if !bridge.isStandardActive {
                Text(NSLocalizedString("Loop uses the values of this profile. Basal rates, carb ratios, insulin sensitivities and delivery limits shown below belong to Standard; changes only affect Standard.", comment: "Notice in Therapy Settings while another therapy profile is active"))
                    .font(.footnote)
                    .foregroundColor(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}

/// Shows the live therapy settings with basal rates, carb ratios, insulin sensitivities and delivery limits taken
/// from the Standard profile. Edits of those always update Standard and only reach Loop while Standard is active.
final class StandardTherapySettingsBridge: ObservableObject, TherapySettingsViewModelDelegate {
    let liveViewModel: TherapySettingsViewModel
    private(set) lazy var displayViewModel: TherapySettingsViewModel = TherapySettingsViewModel(
        therapySettings: liveViewModel.therapySettings,
        delegate: self
    )
    @Published private(set) var isStandardActive = true
    @Published private(set) var activeProfileName: String?

    init(liveViewModel: TherapySettingsViewModel) {
        self.liveViewModel = liveViewModel
        reload()
    }

    private var standard: SavedTherapyProfile? {
        SavedTherapyProfile.ensureStandard(from: liveViewModel.therapySettings)
    }

    func reload() {
        var display = liveViewModel.therapySettings
        if let standard = standard {
            standard.write(into: &display)
            let active = SavedTherapyProfile.activeProfile()
            isStandardActive = active?.isStandardProfile != false
            activeProfileName = active?.displayName
        } else {
            isStandardActive = true
            activeProfileName = nil
        }
        displayViewModel.therapySettings = display
    }

    private var isStandardActiveNow: Bool {
        guard standard != nil else { return true }
        return SavedTherapyProfile.activeProfile()?.isStandardProfile != false
    }

    func syncBasalRateSchedule(items: [RepeatingScheduleValue<Double>], completion: @escaping (Swift.Result<BasalRateSchedule, Error>) -> Void) {
        if isStandardActiveNow {
            liveViewModel.syncBasalRateSchedule(items: items, completion: completion)
        } else if let schedule = BasalRateSchedule(dailyItems: items, timeZone: liveViewModel.therapySettings.basalRateSchedule?.timeZone) {
            completion(.success(schedule))
        } else {
            completion(.failure(SavedTherapyProfileError.invalidSchedule))
        }
    }

    func syncDeliveryLimits(deliveryLimits: DeliveryLimits) async throws -> DeliveryLimits {
        guard isStandardActiveNow else {
            return deliveryLimits
        }
        return try await liveViewModel.syncDeliveryLimits(deliveryLimits: deliveryLimits)
    }

    func saveCompletion(therapySettings: TherapySettings) {
        let live = liveViewModel.therapySettings
        var newLive = therapySettings
        let wasActive = isStandardActiveNow
        var profiles = UserDefaults.standard.savedTherapyProfiles
        if let index = profiles.firstIndex(where: { $0.isStandardProfile }) {
            profiles[index].read(from: therapySettings)
            UserDefaults.standard.savedTherapyProfiles = profiles
            if !wasActive {
                newLive.basalRateSchedule = live.basalRateSchedule
                newLive.carbRatioSchedule = live.carbRatioSchedule
                newLive.insulinSensitivitySchedule = live.insulinSensitivitySchedule
                newLive.maximumBasalRatePerHour = live.maximumBasalRatePerHour
                newLive.maximumBolus = live.maximumBolus
            }
        }

        liveViewModel.therapySettings = newLive
        if let basalRates = newLive.basalRateSchedule {
            liveViewModel.saveBasalRates(basalRates: basalRates)
        }
        // Called from inside the display view model's own save; refresh it afterwards.
        DispatchQueue.main.async {
            self.reload()
        }
    }

    func pumpSupportedIncrements() -> PumpSupportedIncrements? {
        liveViewModel.pumpSupportedIncrements()
    }
}

final class SavedTherapyProfilesModel: ObservableObject {
    @Published private(set) var profiles: [SavedTherapyProfile]
    let liveViewModel: TherapySettingsViewModel

    init(liveViewModel: TherapySettingsViewModel) {
        self.liveViewModel = liveViewModel
        SavedTherapyProfile.ensureStandard(from: liveViewModel.therapySettings)
        self.profiles = UserDefaults.standard.savedTherapyProfiles
    }

    func profile(withID id: UUID) -> SavedTherapyProfile? {
        profiles.first { $0.id == id }
    }

    func isActive(_ profile: SavedTherapyProfile) -> Bool {
        SavedTherapyProfile.activeProfile()?.id == profile.id
    }

    var standardProfile: SavedTherapyProfile? {
        profiles.first { $0.isStandardProfile }
    }

    func profileFromCurrentSettings() -> SavedTherapyProfile? {
        SavedTherapyProfile(
            name: String(format: NSLocalizedString("Profile %d", comment: "Default name of a new therapy profile (1: profile number)"), profiles.count + 1),
            settings: liveViewModel.therapySettings
        )
    }

    func add(_ profile: SavedTherapyProfile) {
        persist(profiles + [profile])
    }

    func save(_ profile: SavedTherapyProfile) {
        persist(profiles.map { $0.id == profile.id ? profile : $0 })
    }

    func delete(atOffsets offsets: IndexSet) {
        var updated = profiles
        let removable = IndexSet(offsets.filter { !profiles[$0].isStandardProfile && !isActive(profiles[$0]) })
        updated.remove(atOffsets: removable)
        persist(updated)
    }

    /// Transfers the whole profile: delivery limits and basal rates to the pump, then all values into Loop's settings.
    func activate(_ profile: SavedTherapyProfile, completion: @escaping (Error?) -> Void) {
        if let label = profile.concentrationLabel {
            completion(SavedTherapyProfileError.concentratedInsulin(label))
            return
        }
        let live = liveViewModel.therapySettings
        if let maximum = profile.maximumBasalRatePerHour ?? live.maximumBasalRatePerHour,
           profile.basalRateSchedule.items.contains(where: { $0.value > maximum + 1e-9 }) {
            completion(SavedTherapyProfileError.basalRateAboveMaximum(maximum))
            return
        }
        let limits = DeliveryLimits(
            maximumBasalRate: (profile.maximumBasalRatePerHour ?? live.maximumBasalRatePerHour).map { LoopQuantity(unit: .internationalUnitsPerHour, doubleValue: $0) },
            maximumBolus: (profile.maximumBolus ?? live.maximumBolus).map { LoopQuantity(unit: .internationalUnit, doubleValue: $0) }
        )
        let previousLimits = DeliveryLimits(
            maximumBasalRate: live.maximumBasalRatePerHour.map { LoopQuantity(unit: .internationalUnitsPerHour, doubleValue: $0) },
            maximumBolus: live.maximumBolus.map { LoopQuantity(unit: .internationalUnit, doubleValue: $0) }
        )
        Task { @MainActor in
            do {
                let syncedLimits = try await self.liveViewModel.syncDeliveryLimits(deliveryLimits: limits)
                self.syncBasalRatesAndApply(profile, syncedLimits: syncedLimits, previousLimits: previousLimits, completion: completion)
            } catch {
                completion(error)
            }
        }
    }

    private func syncBasalRatesAndApply(_ profile: SavedTherapyProfile, syncedLimits: DeliveryLimits, previousLimits: DeliveryLimits, completion: @escaping (Error?) -> Void) {
        liveViewModel.syncBasalRateSchedule(items: profile.basalRateSchedule.items) { result in
            DispatchQueue.main.async {
                switch result {
                case .success(let syncedSchedule):
                    var activated = profile
                    activated.basalRateSchedule = syncedSchedule
                    self.save(activated)
                    UserDefaults.standard.activeSavedTherapyProfileID = activated.id
                    self.apply(activated)
                    completion(nil)
                case .failure(let error):
                    self.restoreDeliveryLimits(previousLimits, pumpLimits: syncedLimits) {
                        completion(error)
                    }
                }
            }
        }
    }

    /// Puts the pump's limits back; if the pump refuses, Loop takes over the pump's limits so both always agree.
    private func restoreDeliveryLimits(_ previousLimits: DeliveryLimits, pumpLimits: DeliveryLimits, completion: @escaping () -> Void) {
        Task { @MainActor in
            do {
                _ = try await self.liveViewModel.syncDeliveryLimits(deliveryLimits: previousLimits)
            } catch {
                self.liveViewModel.saveDeliveryLimits(limits: pumpLimits)
                if var active = SavedTherapyProfile.activeProfile() {
                    active.maximumBasalRatePerHour = pumpLimits.maximumBasalRate?.doubleValue(for: .internationalUnitsPerHour)
                    active.maximumBolus = pumpLimits.maximumBolus?.doubleValue(for: .internationalUnit)
                    self.save(active)
                }
            }
            completion()
        }
    }

    /// Writes the profile into the live therapy settings without talking to the pump.
    func apply(_ profile: SavedTherapyProfile) {
        var settings = liveViewModel.therapySettings
        profile.write(into: &settings)
        liveViewModel.therapySettings = settings
        liveViewModel.saveBasalRates(basalRates: profile.basalRateSchedule)
    }

    private func persist(_ updated: [SavedTherapyProfile]) {
        profiles = updated
        UserDefaults.standard.savedTherapyProfiles = updated
    }
}

/// Backs the stock LoopKitUI schedule editors with a profile instead of the live therapy settings.
/// Edits to the active profile are also applied live (basal rates are synced to the pump first).
final class SavedTherapyProfileEditorModel: ObservableObject, TherapySettingsViewModelDelegate {
    let profileID: UUID
    private let profiles: SavedTherapyProfilesModel
    private(set) lazy var viewModel: TherapySettingsViewModel = TherapySettingsViewModel(therapySettings: profiles.liveViewModel.therapySettings, delegate: self)

    init(profileID: UUID, profiles: SavedTherapyProfilesModel) {
        self.profileID = profileID
        self.profiles = profiles
        reload()
    }

    func reload() {
        guard let profile = profiles.profile(withID: profileID) else { return }
        var settings = profiles.liveViewModel.therapySettings
        profile.write(into: &settings)
        viewModel.therapySettings = settings
    }

    private var isProfileActive: Bool {
        profiles.profile(withID: profileID).map { profiles.isActive($0) } ?? false
    }

    func syncBasalRateSchedule(items: [RepeatingScheduleValue<Double>], completion: @escaping (Swift.Result<BasalRateSchedule, Error>) -> Void) {
        if isProfileActive {
            profiles.liveViewModel.syncBasalRateSchedule(items: items, completion: completion)
        } else if let schedule = BasalRateSchedule(dailyItems: items, timeZone: viewModel.therapySettings.basalRateSchedule?.timeZone) {
            completion(.success(schedule))
        } else {
            completion(.failure(SavedTherapyProfileError.invalidSchedule))
        }
    }

    func syncDeliveryLimits(deliveryLimits: DeliveryLimits) async throws -> DeliveryLimits {
        guard isProfileActive else {
            return deliveryLimits
        }
        return try await profiles.liveViewModel.syncDeliveryLimits(deliveryLimits: deliveryLimits)
    }

    func saveCompletion(therapySettings: TherapySettings) {
        guard var profile = profiles.profile(withID: profileID) else {
            return
        }
        let wasActive = profiles.isActive(profile)
        profile.read(from: therapySettings)
        profiles.save(profile)
        if wasActive {
            profiles.apply(profile)
        }
    }

    func pumpSupportedIncrements() -> PumpSupportedIncrements? {
        profiles.liveViewModel.pumpSupportedIncrements()
    }
}

struct SavedTherapyProfilesView: View {
    @StateObject private var model: SavedTherapyProfilesModel
    @State private var selectedProfileID: UUID?
    @State private var newProfileSource: SavedTherapyProfile?
    @State private var createdProfileID: UUID?

    init(liveViewModel: TherapySettingsViewModel) {
        _model = StateObject(wrappedValue: SavedTherapyProfilesModel(liveViewModel: liveViewModel))
    }

    var body: some View {
        List {
            Section(footer: Text(NSLocalizedString("A profile is a set of basal rates, carb ratios, insulin sensitivities and delivery limits. Activating a profile sends its basal rates and limits to the pump and makes it your current therapy settings.", comment: "Footer of the therapy profiles list"))) {
                ForEach(model.profiles) { profile in
                    NavigationLink(destination: SavedTherapyProfileDetailView(profileID: profile.id, profiles: model),
                                   tag: profile.id,
                                   selection: $selectedProfileID) {
                        HStack {
                            Text(profile.name)
                            if profile.isStandardProfile {
                                Image(systemName: "lock.fill")
                                    .font(.caption)
                                    .foregroundColor(.secondary)
                            }
                            if let label = profile.concentrationLabel {
                                Text(label)
                                    .font(.caption)
                                    .foregroundColor(.orange)
                            }
                            Spacer()
                            if model.isActive(profile) {
                                Text(NSLocalizedString("Active", comment: "Marker for the active therapy profile"))
                                    .foregroundColor(.secondary)
                            }
                        }
                    }
                    .deleteDisabled(profile.isStandardProfile || model.isActive(profile))
                }
                .onDelete(perform: model.delete(atOffsets:))
            }

            Section {
                Button(NSLocalizedString("New Profile from Current Settings", comment: "Button that creates a therapy profile from the current therapy settings")) {
                    newProfileSource = model.profileFromCurrentSettings()
                }
            }
        }
        .listStyle(.insetGrouped)
        .navigationTitle(Text(NSLocalizedString("Profiles", comment: "Title of the therapy profiles list")))
        .sheet(item: $newProfileSource, onDismiss: {
            selectedProfileID = createdProfileID
            createdProfileID = nil
        }) { source in
            NewSavedTherapyProfileSheet(source: source, defaultName: source.name) { profile in
                model.add(profile)
                createdProfileID = profile.id
            }
        }
    }
}

/// Confirms the name before a profile is created.
struct NewSavedTherapyProfileSheet: View {
    let source: SavedTherapyProfile
    let onCreate: (SavedTherapyProfile) -> Void

    @Environment(\.presentationMode) private var presentationMode
    @State private var name: String

    init(source: SavedTherapyProfile, defaultName: String, onCreate: @escaping (SavedTherapyProfile) -> Void) {
        self.source = source
        self.onCreate = onCreate
        _name = State(initialValue: defaultName)
    }

    var body: some View {
        NavigationView {
            Form {
                Section(header: Text(NSLocalizedString("Name", comment: "Header of the therapy profile name field"))) {
                    TextField(NSLocalizedString("Name", comment: "Placeholder of the therapy profile name field"), text: $name)
                }
            }
            .navigationTitle(Text(NSLocalizedString("New Profile", comment: "Title of the sheet that creates a therapy profile")))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(NSLocalizedString("Cancel", comment: "Cancel creating a therapy profile")) {
                        presentationMode.wrappedValue.dismiss()
                    }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(NSLocalizedString("Create", comment: "Create the therapy profile"), action: create)
                        .disabled(name.trimmingCharacters(in: .whitespaces).isEmpty)
                }
            }
        }
    }

    private func create() {
        onCreate(source.copy(named: name.trimmingCharacters(in: .whitespaces)))
        presentationMode.wrappedValue.dismiss()
    }
}

struct SavedTherapyProfileDetailView: View {
    private enum Editor: Hashable {
        case basalRates
        case carbRatios
        case insulinSensitivities
        case deliveryLimits
    }

    @ObservedObject var profiles: SavedTherapyProfilesModel
    @StateObject private var editor: SavedTherapyProfileEditorModel
    @State private var name: String
    @State private var activeEditor: Editor?
    @State private var activationTarget: SavedTherapyProfile?
    @State private var isActivating = false
    @State private var activationErrorMessage: String?
    @State private var copySource: SavedTherapyProfile?

    init(profileID: UUID, profiles: SavedTherapyProfilesModel) {
        self.profiles = profiles
        _editor = StateObject(wrappedValue: SavedTherapyProfileEditorModel(profileID: profileID, profiles: profiles))
        _name = State(initialValue: profiles.profile(withID: profileID)?.name ?? "")
    }

    private var profile: SavedTherapyProfile? {
        profiles.profile(withID: editor.profileID)
    }

    var body: some View {
        List {
            Section(header: Text(NSLocalizedString("Name", comment: "Header of the therapy profile name field"))) {
                TextField(NSLocalizedString("Name", comment: "Placeholder of the therapy profile name field"), text: $name)
                    .disabled(profile?.isStandardProfile == true)
            }

            Section {
                NavigationLink(destination: BasalRateScheduleEditor(mode: .settings, therapySettingsViewModel: editor.viewModel, didSave: closeEditor),
                               tag: Editor.basalRates,
                               selection: $activeEditor) {
                    Text(NSLocalizedString("Basal Rates", comment: "Therapy profile basal rates row"))
                }
                NavigationLink(destination: CarbRatioScheduleEditor(mode: .settings, therapySettingsViewModel: editor.viewModel, didSave: closeEditor),
                               tag: Editor.carbRatios,
                               selection: $activeEditor) {
                    Text(NSLocalizedString("Carb Ratios", comment: "Therapy profile carb ratios row"))
                }
                NavigationLink(destination: InsulinSensitivityScheduleEditor(mode: .settings, therapySettingsViewModel: editor.viewModel, didSave: closeEditor),
                               tag: Editor.insulinSensitivities,
                               selection: $activeEditor) {
                    Text(NSLocalizedString("Insulin Sensitivities", comment: "Therapy profile insulin sensitivities row"))
                }
                if editor.viewModel.pumpSupportedIncrements() != nil {
                    NavigationLink(destination: DeliveryLimitsEditor(mode: .settings, therapySettingsViewModel: editor.viewModel, didSave: closeEditor),
                                   tag: Editor.deliveryLimits,
                                   selection: $activeEditor) {
                        Text(NSLocalizedString("Delivery Limits", comment: "Therapy profile delivery limits row"))
                    }
                }
            }

            if let profile = profile {
                Section {
                    Button(NSLocalizedString("Create Copy…", comment: "Button that opens the sheet to create a copy of a therapy profile")) {
                        copySource = profile
                    }
                }
            }

            Section(footer: Text(NSLocalizedString("Only one profile is active at a time. Changes to the active profile are applied immediately; basal rate changes are sent to the pump. Deactivating a profile returns to Standard.", comment: "Footer of the therapy profile activation section"))) {
                if let profile = profile, profiles.isActive(profile) {
                    Label(NSLocalizedString("Active Profile", comment: "Shown when the therapy profile is the active one"), systemImage: "checkmark.circle.fill")
                    if !profile.isStandardProfile, let standard = profiles.standardProfile {
                        activationButton(
                            title: NSLocalizedString("Deactivate (Back to Standard)", comment: "Button that deactivates a therapy profile and activates Standard"),
                            confirmationTitle: NSLocalizedString("Back to Standard?", comment: "Title of the confirmation to deactivate a therapy profile"),
                            target: standard
                        )
                    }
                } else if let profile = profile {
                    if let label = profile.concentrationLabel {
                        Text(SavedTherapyProfileError.concentratedInsulin(label).localizedDescription)
                            .foregroundColor(.secondary)
                    } else {
                        activationButton(
                            title: NSLocalizedString("Activate Profile", comment: "Button that activates a therapy profile"),
                            confirmationTitle: NSLocalizedString("Activate Profile?", comment: "Title of the therapy profile activation confirmation"),
                            target: profile
                        )
                    }
                }
            }
        }
        .listStyle(.insetGrouped)
        .navigationTitle(Text(name))
        .onChange(of: name) { newName in
            guard var profile = profile else { return }
            profile.name = newName
            profiles.save(profile)
        }
        .alert(NSLocalizedString("Activation Failed", comment: "Title of the therapy profile activation error"), isPresented: Binding(
            get: { activationErrorMessage != nil },
            set: { if !$0 { activationErrorMessage = nil } }
        )) {
            Button(NSLocalizedString("OK", comment: "Dismiss the therapy profile activation error"), role: .cancel) {}
        } message: {
            Text(activationErrorMessage ?? "")
        }
        .sheet(item: $copySource) { source in
            NewSavedTherapyProfileSheet(
                source: source,
                defaultName: String(format: NSLocalizedString("%@ Copy", comment: "Default name of a copy of a therapy profile (1: original name)"), source.name),
                onCreate: profiles.add
            )
        }
    }

    private func closeEditor() {
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) {
            activeEditor = nil
        }
    }

    private func activationButton(title: String, confirmationTitle: String, target: SavedTherapyProfile) -> some View {
        Button {
            activationTarget = target
        } label: {
            HStack {
                Text(title)
                if isActivating {
                    Spacer()
                    ProgressView()
                }
            }
        }
        .disabled(isActivating)
        .alert(confirmationTitle, isPresented: Binding(
            get: { activationTarget?.id == target.id },
            set: { if !$0 { activationTarget = nil } }
        )) {
            Button(NSLocalizedString("Activate", comment: "Confirm therapy profile activation")) {
                activate(target)
            }
            Button(NSLocalizedString("Cancel", comment: "Cancel therapy profile activation"), role: .cancel) {}
        } message: {
            Text(String(format: NSLocalizedString("The basal rates of “%1$@” are sent to the pump now. Carb ratios and insulin sensitivities take effect immediately.", comment: "Message of the therapy profile activation confirmation (1: profile name)"), target.name))
        }
    }

    private func activate(_ target: SavedTherapyProfile) {
        isActivating = true
        profiles.activate(target) { error in
            editor.reload()
            isActivating = false
            activationErrorMessage = error?.localizedDescription
        }
    }
}
