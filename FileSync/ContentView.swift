//
//  ContentView.swift
//  FileSync
//
//  Created by Edward Hsu on 2026/6/17.
//

import SwiftUI
import SwiftData
import AppKit

struct ContentView: View {
    @Environment(\.modelContext) private var modelContext
    @Environment(SyncCoordinator.self) private var syncCoordinator
    @Environment(VolumeMonitor.self) private var volumeMonitor
    @Environment(AppUIState.self) private var appUIState

    @Query(sort: \SyncTaskDataModel.name) private var tasks: [SyncTaskDataModel]
    @ObservedObject private var languageManager = LanguageManager.shared

    private var appVersion: String {
        Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "1.2"
    }

    @State private var selectedTab = 0 // 0: Sync Tasks, 1: History
    @State private var searchText = ""
    @State private var isSearching = false

    // For adding/editing tasks
    @State private var showingAddTask = false
    @State private var editingTask: SyncTaskDataModel?

    // UI Helpers
    @State private var isHoveringTab0 = false
    @State private var isHoveringTab1 = false
    @State private var isHoveringGear = false

    private var filteredTasks: [SyncTaskDataModel] {
        if searchText.isEmpty {
            return tasks
        } else {
            return tasks.filter { $0.name.localizedCaseInsensitiveContains(searchText) }
        }
    }

    private var footerStatusColor: Color {
        if syncCoordinator.syncingCount > 0 {
            return .blue
        }
        if tasks.contains(where: { $0.lastRunStatus == .error }) {
            return .red
        }
        return .green
    }

    private var isPresentingAnySheet: Bool {
        showingAddTask || editingTask != nil || appUIState.showingPreferences
    }
    private var footerStatusMessage: String {
        let syncingCount = syncCoordinator.syncingCount
        if syncingCount > 0 {
            return String(format: L10n.statusMessageSyncing, syncingCount)
        }
        let errorCount = tasks.filter { $0.lastRunStatus == .error }.count
        if errorCount > 0 {
            return String(format: L10n.statusMessageErrors, errorCount)
        }
        return L10n.statusMessageAllSynced
    }

    var body: some View {
        @Bindable var uiState = appUIState

        VStack(spacing: 0) {
            // Header
            VStack(spacing: 12) {
                HStack {
                    Image("AppLogo")
                        .resizable()
                        .aspectRatio(contentMode: .fit)
                        .frame(width: 32, height: 32)

                    Text(L10n.appName)
                        .font(.system(size: 16, weight: .bold))
                        .foregroundColor(.primary)

                    Spacer()

                    // Add Button
                    HoverIconButton(
                        systemImage: "plus",
                        iconFontSize: 14,
                        iconFontWeight: .medium,
                        buttonSize: 24,
                        isCircular: true,
                        baseColor: .primary.opacity(0.8),
                        hoverColor: .primary,
                        baseBackgroundColor: .primary.opacity(0.08),
                        hoverBackgroundColor: .primary.opacity(0.16),
                        baseBorderColor: nil,
                        hoverBorderColor: nil,
                        tooltip: L10n.addSyncTask
                    ) {
                        showingAddTask = true
                    }

                    // Settings/Cog Button with Dropdown Menu
                    Menu {
                        Button(L10n.runAllSyncs) {
                            syncCoordinator.runAllSyncs()
                        }
                        Button(L10n.pauseAllSyncs) {
                            syncCoordinator.pauseAllSyncs()
                        }
                        Divider()
                        Button(L10n.preferences) {
                            appUIState.showingPreferences = true
                        }
                        Divider()
                        Button(L10n.aboutFileSync) {
                            AboutWindowController.shared.show()
                        }
                        Button(L10n.quitFileSync) {
                            NSApplication.shared.terminate(nil)
                        }
                    } label: {
                        Image(systemName: "gearshape")
                            .font(.system(size: 14))
                            .foregroundColor(isHoveringGear ? .primary : .primary.opacity(0.8))
                            .frame(width: 24, height: 24)
                            .background(isHoveringGear ? Color.primary.opacity(0.16) : Color.primary.opacity(0.08))
                            .clipShape(Circle())
                    }
                    .buttonStyle(.plain)
                    .menuIndicator(.hidden)
                    .frame(width: 24, height: 24)
                    .help(L10n.settings)
                    .onHover { hovering in
                        withAnimation(.easeOut(duration: 0.15)) {
                            isHoveringGear = hovering
                        }
                    }
                }
                .padding(.horizontal, 16)
                .padding(.top, 16)

                // Tabs and Search Bar Toggle
                HStack(spacing: 16) {
                    HStack(spacing: 16) {
                        Button(action: { selectedTab = 0 }) {
                            VStack(spacing: 4) {
                                Text(L10n.syncTasks)
                                    .font(.system(size: 13, weight: selectedTab == 0 ? .bold : .medium))
                                    .foregroundColor(selectedTab == 0 ? .primary : (isHoveringTab0 ? .primary.opacity(0.9) : .primary.opacity(0.6)))

                                if selectedTab == 0 {
                                    RoundedRectangle(cornerRadius: 1)
                                        .fill(Color(red: 0.95, green: 0.20, blue: 0.45))
                                        .frame(height: 2)
                                } else {
                                    Color.clear.frame(height: 2)
                                }
                            }
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .onHover { hovering in
                            isHoveringTab0 = hovering
                        }
                        .animation(.easeInOut(duration: 0.15), value: isHoveringTab0)

                        Button(action: { selectedTab = 1 }) {
                            VStack(spacing: 4) {
                                Text(L10n.history)
                                    .font(.system(size: 13, weight: selectedTab == 1 ? .bold : .medium))
                                    .foregroundColor(selectedTab == 1 ? .primary : (isHoveringTab1 ? .primary.opacity(0.9) : .primary.opacity(0.6)))

                                if selectedTab == 1 {
                                    RoundedRectangle(cornerRadius: 1)
                                        .fill(Color(red: 0.95, green: 0.20, blue: 0.45))
                                        .frame(height: 2)
                                } else {
                                    Color.clear.frame(height: 2)
                                }
                            }
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .onHover { hovering in
                            isHoveringTab1 = hovering
                        }
                        .animation(.easeInOut(duration: 0.15), value: isHoveringTab1)
                    }

                    Spacer()

                    // Search toggle
                    Button(action: {
                        withAnimation(.spring(response: 0.3, dampingFraction: 0.8)) {
                            isSearching.toggle()
                            if !isSearching {
                                searchText = ""
                            }
                        }
                    }) {
                        Image(systemName: "magnifyingglass")
                            .font(.system(size: 13))
                            .foregroundColor(isSearching ? .primary : .primary.opacity(0.6))
                    }
                    .buttonStyle(.plain)
                    .help(L10n.searchTasks)
                }
                .padding(.horizontal, 16)

                if isSearching {
                    HStack {
                        Image(systemName: "magnifyingglass")
                            .foregroundColor(.primary.opacity(0.4))
                            .font(.system(size: 12))

                        TextField(selectedTab == 0 ? L10n.searchPlaceholder : L10n.searchHistoryPlaceholder, text: $searchText)
                            .textFieldStyle(.plain)
                            .foregroundColor(.primary)
                            .font(.system(size: 12))

                        if !searchText.isEmpty {
                            Button(action: { searchText = "" }) {
                                Image(systemName: "xmark.circle.fill")
                                    .foregroundColor(.primary.opacity(0.4))
                                    .font(.system(size: 12))
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(.horizontal, 8)
                    .padding(.vertical, 6)
                    .background(Color.primary.opacity(0.06))
                    .cornerRadius(6)
                    .padding(.horizontal, 16)
                    .transition(.move(edge: .top).combined(with: .opacity))
                }
            }
            .padding(.bottom, 8)
            .background(Color.clear)

            Divider()
                .background(Color.primary.opacity(0.1))

            // Main List Area
            ZStack {
                Color.clear
                    .ignoresSafeArea()

                if selectedTab == 0 {
                    // Sync Tasks Tab
                    if filteredTasks.isEmpty {
                        VStack(spacing: 16) {
                            Spacer()
                            Image(systemName: "arrow.triangle.2.circlepath.camera")
                                .font(.system(size: 48))
                                .foregroundColor(.primary.opacity(0.2))
                            Text(searchText.isEmpty ? L10n.noTasks : L10n.noMatchingTasks)
                                .font(.system(size: 14, weight: .medium))
                                .foregroundColor(.primary.opacity(0.4))
                            if searchText.isEmpty {
                                Button(action: { showingAddTask = true }) {
                                    Text(L10n.addSyncTask)
                                        .font(.system(size: 12, weight: .semibold))
                                        .foregroundColor(.white)
                                        .padding(.horizontal, 16)
                                        .padding(.vertical, 8)
                                        .background(AppTheme.jetBrainsGradient)
                                        .cornerRadius(6)
                                }
                                .buttonStyle(.plain)
                            }
                            Spacer()
                        }
                    } else {
                        ScrollView {
                            LazyVStack(spacing: 8) {
                                ForEach(filteredTasks) { dataModel in
                                    TaskRowView(
                                        dataModel: dataModel,
                                        activeStatus: syncCoordinator.activeStatus(for: dataModel.id),
                                        onStartSync: { syncCoordinator.startSync(taskId: dataModel.id) },
                                        onCancelSync: { syncCoordinator.cancelSync(taskId: dataModel.id) },
                                        onToggleEnabled: { syncCoordinator.toggleEnabled(dataModel) },
                                        onDelete: { syncCoordinator.deleteTask(dataModel) },
                                        onEdit: { editingTask = dataModel }
                                    )
                                }
                            }
                            .padding(12)
                        }
                    }
                } else {
                    // History Tab
                    HistoryListView(tasks: tasks, searchText: searchText)
                }
            }

            Divider()
                .background(Color.primary.opacity(0.1))

            // Footer status bar
            HStack {
                Circle()
                    .fill(footerStatusColor)
                    .frame(width: 6, height: 6)

                Text(footerStatusMessage)
                    .font(.system(size: 10, weight: .medium))
                    .foregroundColor(.primary.opacity(0.5))

                Spacer()

                Text("\(L10n.version) \(appVersion)")
                    .font(.system(size: 9))
                    .foregroundColor(.primary.opacity(0.3))
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
            .background(Color.clear)
        }
        .frame(width: 420, height: 500)
        .sheet(isPresented: $showingAddTask) {
            TaskFormView(
                title: L10n.addSyncTask,
                onSave: { syncTask in
                    let newDataModel = SyncTaskDataModel.fromSyncTask(syncTask)
                    modelContext.insert(newDataModel)
                    try? modelContext.save()
                    showingAddTask = false
                },
                onCancel: {
                    showingAddTask = false
                }
            )
            .environment(volumeMonitor)
        }
        .sheet(item: $editingTask) { taskDataModel in
            TaskFormView(
                title: L10n.editSyncTask,
                task: taskDataModel.toSyncTask(),
                onSave: { modifiedSyncTask in
                    var mergedTask = modifiedSyncTask
                    mergedTask.runs = taskDataModel.decodedRuns()
                    taskDataModel.update(with: mergedTask)
                    try? modelContext.save()
                    editingTask = nil
                },
                onCancel: {
                    editingTask = nil
                }
            )
            .environment(volumeMonitor)
        }
        .sheet(isPresented: $uiState.showingPreferences) {
            PreferencesView()
        }
        .onChange(of: isPresentingAnySheet, initial: true) { _, presenting in
            appUIState.isPresentingSheet = presenting
        }
        .onChange(of: appUIState.dismissToken) { _, _ in
            showingAddTask = false
            editingTask = nil
            appUIState.showingPreferences = false
        }
        .applyAppAppearance()
    }
}

#Preview {
    let container = try! ModelContainer(
        for: SyncTaskDataModel.self,
        configurations: ModelConfiguration(isStoredInMemoryOnly: true)
    )
    ContentView()
        .modelContainer(container)
        .environment(SyncCoordinator(modelContainer: container))
        .environment(VolumeMonitor(startObserving: false))
        .environment(AppUIState())
}
