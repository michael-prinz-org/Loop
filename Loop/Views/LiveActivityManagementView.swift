//
//  LiveActivityManagementView.swift
//  Loop
//
//  Created by Bastiaan Verhaar on 04/07/2024.
//  Copyright © 2024 LoopKit Authors. All rights reserved.
//

import SwiftUI
import LoopKitUI
import LoopCore
import HealthKit

struct LiveActivityManagementView: View {
    @StateObject private var viewModel = LiveActivityManagementViewModel()
    @State private var previousViewModel = LiveActivityManagementViewModel()
    
    @State private var isDirty = false
   
    var body: some View {
        VStack {
            List {
                Section(header: Text("Lock Screen / Dynamic Island / CarPlay")) {
                    Toggle(NSLocalizedString("Enabled", comment: "Title for enable live activity toggle"), isOn: $viewModel.enabled)
                        .onChange(of: viewModel.enabled) {
                            self.isDirty = previousViewModel.enabled != viewModel.enabled
                        }
                }

                Section(header: Text("Select Lock Screen Display Options")){
                    ExpandableSetting(
                        isEditing: $viewModel.isEditingMode,
                        leadingValueContent: {
                            Text(NSLocalizedString("Mode", comment: "Title for mode live activity toggle"))
                                .foregroundStyle(viewModel.isEditingMode ? .blue : .primary)
                        },
                        trailingValueContent: {
                            Text(viewModel.mode.name())
                                .foregroundStyle(viewModel.isEditingMode ? .blue : .primary)
                        },
                        expandedContent: {
                            Picker(selection: $viewModel.mode.animation(), label: EmptyView()) {
                                ForEach(LiveActivityMode.all, id: \.self) { mode in
                                    Text(mode.name()).tag(mode)
                                }
                            }
                            .pickerStyle(.wheel)
                            .labelsHidden()
                        }
                    )
                    .onChange(of: viewModel.mode) {
                        self.isDirty = previousViewModel.mode != viewModel.mode
                    }
                }
                
                Section(header: Text("Display Control Options")) {
                    Toggle(NSLocalizedString("Display prediction in plot", comment: "Title for prediction line toggle"), isOn: $viewModel.addPredictiveLine)
                        .transition(.move(edge: viewModel.mode == .large ? .top : .bottom))
                        .onChange(of: viewModel.addPredictiveLine) {
                            self.isDirty = previousViewModel.addPredictiveLine != viewModel.addPredictiveLine
                        }
                }
                
                Section(header: Text("Configure Lock Screen / Carplay Row")) {
                    NavigationLink(
                        destination: LiveActivityBottomRowManagerView(),
                        label: { Text(NSLocalizedString("Configure Display", comment: "")) }
                    )
                }
            }
            .animation(.easeInOut, value: UUID())
            .insetGroupedListStyle()
            
            Spacer()
            Button(action: save) {
                Text(NSLocalizedString("Save", comment: ""))
            }
            .buttonStyle(ActionButtonStyle())
            .disabled(!isDirty)
            .padding([.bottom, .horizontal])
        }
            .navigationBarTitle(Text(NSLocalizedString("Live activity", comment: "Live activity screen title")))
    }
    
    private func save() {
        var settings = UserDefaults.standard.liveActivity ?? LiveActivitySettings()
        settings.enabled = viewModel.enabled
        settings.mode = viewModel.mode
        settings.addPredictiveLine = viewModel.addPredictiveLine

        UserDefaults.standard.liveActivity = settings
        NotificationCenter.default.post(name: .LiveActivitySettingsChanged, object: settings)
        
        self.isDirty = false
        previousViewModel = LiveActivityManagementViewModel()
    }
}
