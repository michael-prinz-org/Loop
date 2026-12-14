//
//  LogView.swift
//  Loop
//
//  Copyright © 2026 LoopKit Authors. All rights reserved.
//

import Combine
import SwiftUI

struct LogView: View {
    @ObservedObject private var store = InAppLogStore.shared

    @State private var searchText = ""
    @State private var displayLimit = 100
    @State private var minimumLevel: InAppLogLevel = .debug
    @State private var selectedCategory: String?

    private static let countOptions = [10, 25, 50, 100, 250, 500, 1000, 2000, 5000, 10000]

    private static let timeFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateFormat = "HH:mm:ss.SSS"
        return formatter
    }()

    var body: some View {
        VStack(spacing: 0) {
            enableBar
            Divider()
            ResourceUsageBar()
            Divider()
            controlBar
            Divider()
            content
        }
        .navigationTitle(Text(NSLocalizedString("Logs", comment: "Title of the in-app log view")))
        .navigationBarTitleDisplayMode(.inline)
        .searchable(text: $searchText, prompt: Text(NSLocalizedString("Search messages", comment: "Search field prompt in the log view")))
        .toolbar {
            ToolbarItem(placement: .navigationBarTrailing) {
                Button {
                    store.clear()
                } label: {
                    Image(systemName: "trash")
                }
                .accessibilityLabel(Text(NSLocalizedString("Clear", comment: "Clear logs button accessibility label")))
            }
        }
        // Keep the Settings sheet from swipe-dismissing while viewing logs; use the back button instead.
        .interactiveDismissDisabled()
    }

    private var enableBar: some View {
        VStack(alignment: .leading, spacing: 2) {
            Toggle(isOn: Binding(
                get: { store.isCapturing },
                set: { store.setCapturing($0) }
            )) {
                Text(NSLocalizedString("Enable logging", comment: "Toggle label to enable in-app log capture"))
                    .font(.subheadline)
            }
            if !store.isCapturing {
                Text(NSLocalizedString("Logging is off. New messages are not captured.", comment: "Hint shown in the log view when in-app log capture is disabled"))
                    .font(.caption2)
                    .foregroundColor(.secondary)
            }
        }
        .padding(.horizontal)
        .padding(.vertical, 8)
    }

    private var controlBar: some View {
        HStack(spacing: 12) {
            countMenu
            Spacer(minLength: 0)
            levelMenu
            Spacer(minLength: 0)
            categoryMenu
        }
        .padding(.horizontal)
        .padding(.vertical, 8)
    }

    private var countMenu: some View {
        Menu {
            ForEach(Self.countOptions, id: \.self) { count in
                Button {
                    displayLimit = count
                } label: {
                    let title = String(format: NSLocalizedString("Last %d", comment: "Log entry count option (1: number of entries)"), count)
                    if displayLimit == count {
                        Label(title, systemImage: "checkmark")
                    } else {
                        Text(title)
                    }
                }
            }
        } label: {
            menuLabel(systemImage: "number", text: String(format: NSLocalizedString("Last %d", comment: "Log entry count option (1: number of entries)"), displayLimit))
        }
    }

    private var levelMenu: some View {
        Menu {
            levelButton(level: .debug)
            levelButton(level: .info)
            levelButton(level: .notice)
            levelButton(level: .error)
        } label: {
            menuLabel(systemImage: "line.3.horizontal.decrease.circle", text: levelFilterTitle(minimumLevel))
        }
    }

    private func levelFilterTitle(_ level: InAppLogLevel) -> String {
        switch level {
        case .debug: return NSLocalizedString("All levels", comment: "Log level filter option")
        case .info: return NSLocalizedString("Info & up", comment: "Log level filter option")
        case .notice: return NSLocalizedString("Default & up", comment: "Log level filter option")
        case .error, .fault: return NSLocalizedString("Errors only", comment: "Log level filter option")
        }
    }

    private func levelButton(level: InAppLogLevel) -> some View {
        let title = levelFilterTitle(level)
        return Button {
            minimumLevel = level
        } label: {
            if minimumLevel == level {
                Label(title, systemImage: "checkmark")
            } else {
                Text(title)
            }
        }
    }

    private var categoryMenu: some View {
        Menu {
            Button {
                selectedCategory = nil
            } label: {
                let title = NSLocalizedString("All categories", comment: "Category filter option")
                if selectedCategory == nil {
                    Label(title, systemImage: "checkmark")
                } else {
                    Text(title)
                }
            }
            ForEach(store.categories(), id: \.self) { category in
                Button {
                    selectedCategory = category
                } label: {
                    if selectedCategory == category {
                        Label(category, systemImage: "checkmark")
                    } else {
                        Text(category)
                    }
                }
            }
        } label: {
            menuLabel(systemImage: "tag", text: selectedCategory ?? NSLocalizedString("All categories", comment: "Category filter option"))
        }
    }

    private func menuLabel(systemImage: String, text: String) -> some View {
        HStack(spacing: 4) {
            Image(systemName: systemImage)
            Text(text).lineLimit(1)
            Image(systemName: "chevron.down").font(.caption2)
        }
        .font(.footnote)
    }

    @ViewBuilder
    private var content: some View {
        let entries = filteredEntries
        if entries.isEmpty {
            VStack {
                Spacer()
                Text(NSLocalizedString("No log entries", comment: "Empty state for the log view"))
                    .foregroundColor(.secondary)
                Spacer()
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            List(entries) { entry in
                row(for: entry)
            }
            .listStyle(.plain)
        }
    }

    private var filteredEntries: [InAppLogEntry] {
        var entries = store.allEntries()
        if let selectedCategory {
            entries = entries.filter { $0.category == selectedCategory }
        }
        if minimumLevel != .debug {
            entries = entries.filter { $0.level >= minimumLevel }
        }
        let query = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        if !query.isEmpty {
            entries = entries.filter {
                $0.message.localizedCaseInsensitiveContains(query) || $0.category.localizedCaseInsensitiveContains(query)
            }
        }
        // Show the most recent `displayLimit` entries, newest first.
        return Array(entries.suffix(displayLimit).reversed())
    }

    private func row(for entry: InAppLogEntry) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 6) {
                Image(systemName: entry.level.systemImageName)
                    .font(.caption2)
                    .foregroundColor(color(for: entry.level))
                Text(entry.category)
                    .font(.caption2)
                    .foregroundColor(.secondary)
                Spacer()
                Text(Self.timeFormatter.string(from: entry.date))
                    .font(.caption2)
                    .foregroundColor(.secondary)
                    .monospacedDigit()
            }
            Text(entry.message)
                .font(.system(.footnote, design: .monospaced))
                .fixedSize(horizontal: false, vertical: true)
                .textSelection(.enabled)
        }
        .padding(.vertical, 2)
    }

    private func color(for level: InAppLogLevel) -> Color {
        switch level {
        case .debug: return .secondary
        case .info: return .accentColor
        case .notice: return .primary
        case .error: return .orange
        case .fault: return .red
        }
    }
}

/// Separate view so its periodic refresh does not re-filter the log list.
private struct ResourceUsageBar: View {
    @State private var usage = ResourceUsage.current()
    @State private var storage: ResourceUsage.Storage?

    private let refreshTimer = Timer.publish(every: 5, on: .main, in: .common).autoconnect()

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(usage.memoryDescription)
            Text(usage.cpuDescription)
            Text(storage.map(ResourceUsage.storageDescription) ?? "Storage …")
        }
        .font(.caption2.monospacedDigit())
        .foregroundColor(.secondary)
        .lineLimit(1)
        .minimumScaleFactor(0.8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal)
        .padding(.vertical, 6)
        .onReceive(refreshTimer) { _ in
            usage = ResourceUsage.current()
        }
        .task {
            storage = await Task.detached(priority: .utility) { ResourceUsage.storage() }.value
        }
    }
}
