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
    @Query(sort: \SyncTaskDataModel.name) private var tasks: [SyncTaskDataModel]
    @ObservedObject private var languageManager = LanguageManager.shared
    @AppStorage("AppAppearance") private var appAppearance: String = "system"
    
    private var appVersion: String {
        Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "1.1.0"
    }
    
    private var preferredColorScheme: ColorScheme? {
        switch appAppearance {
        case "light":
            return .light
        case "dark":
            return .dark
        default:
            return nil
        }
    }
    
    @State private var selectedTab = 0 // 0: Sync Tasks, 1: History
    @State private var searchText = ""
    @State private var isSearching = false
    
    // For adding/editing tasks
    @State private var showingAddTask = false
    @State private var editingTask: SyncTaskDataModel?
    @State private var showingPreferences = false
    
    @State private var detectedVolumes: [VolumeInfo] = []
    
    // In-memory real-time sync status map to avoid frequent database writes
    @State private var activeSyncStatuses: [UUID: (progress: Double, message: String, status: SyncRunStatus)] = [:]
    
    // UI Helpers
    @State private var hoveringTaskId: UUID?
    @State private var isHoveringTab0 = false
    @State private var isHoveringTab1 = false
    @State private var isHoveringAdd = false
    @State private var isHoveringGear = false
    
    // Gradient definition for JetBrains signature style
    private let jetBrainsGradient = LinearGradient(
        colors: [
            Color(red: 0.95, green: 0.20, blue: 0.45), // Pink
            Color(red: 0.70, green: 0.15, blue: 0.85), // Purple
            Color(red: 0.15, green: 0.65, blue: 0.95)  // Blue
        ],
        startPoint: .topLeading,
        endPoint: .bottomTrailing
    )
    
    var filteredTasks: [SyncTaskDataModel] {
        if searchText.isEmpty {
            return tasks
        } else {
            return tasks.filter { $0.name.localizedCaseInsensitiveContains(searchText) }
        }
    }
    
    var body: some View {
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
                    Button(action: {
                        showingAddTask = true
                    }) {
                        Image(systemName: "plus")
                            .font(.system(size: 14, weight: .medium))
                            .foregroundColor(isHoveringAdd ? .primary : .primary.opacity(0.8))
                            .frame(width: 24, height: 24)
                            .background(isHoveringAdd ? Color.primary.opacity(0.16) : Color.primary.opacity(0.08))
                            .clipShape(Circle())
                    }
                    .buttonStyle(.plain)
                    .help(L10n.addSyncTask)
                    .onHover { hovering in
                        withAnimation(.easeOut(duration: 0.15)) {
                            isHoveringAdd = hovering
                        }
                    }
                    
                    // Settings/Cog Button with Dropdown Menu
                    Menu {
                        Button(L10n.runAllSyncs) {
                            runAllSyncs()
                        }
                        Button(L10n.pauseAllSyncs) {
                            pauseAllSyncs()
                        }
                        Divider()
                        Button(L10n.preferences) {
                            showingPreferences = true
                        }
                        // Button(L10n.checkForUpdates) {
                        //     // Update logic
                        // }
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
                                
                                // Tab indicator line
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
                }
                .padding(.horizontal, 16)
                
                if isSearching {
                    HStack {
                        Image(systemName: "magnifyingglass")
                            .foregroundColor(.primary.opacity(0.4))
                            .font(.system(size: 12))
                        
                        TextField(L10n.searchPlaceholder, text: $searchText)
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
                // Background dark theme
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
                                        .background(jetBrainsGradient)
                                        .cornerRadius(6)
                                }
                                .buttonStyle(.plain)
                            }
                            Spacer()
                        }
                    } else {
                        ScrollView {
                            LazyVStack(spacing: 8) {
                                ForEach(filteredTasks) { task in
                                    taskRow(for: task)
                                }
                            }
                            .padding(12)
                        }
                    }
                } else {
                    // History Tab
                    historyView()
                }
            }
            
            Divider()
                .background(Color.primary.opacity(0.1))
            
            // Footer status bar
            HStack {
                Circle()
                    .fill(tasks.map { $0.toSyncTask() }.contains(where: { $0.lastRun?.status == .syncing }) ? Color.blue : Color.green)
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
        // Add & Edit sheet sheets
        .sheet(isPresented: $showingAddTask) {
            TaskFormView(
                title: L10n.addSyncTask,
                detectedVolumes: $detectedVolumes,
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
        }
        .sheet(item: $editingTask) { taskDataModel in
            TaskFormView(
                title: L10n.editSyncTask,
                task: taskDataModel.toSyncTask(),
                detectedVolumes: $detectedVolumes,
                onSave: { modifiedSyncTask in
                    taskDataModel.update(with: modifiedSyncTask)
                    try? modelContext.save()
                    editingTask = nil
                },
                onCancel: {
                    editingTask = nil
                }
            )
        }
        .sheet(isPresented: $showingPreferences) {
            PreferencesView()
        }
        .onAppear {
            refreshVolumes()
            
            // Observe volume mounts/unmounts in real-time
            NotificationCenter.default.addObserver(
                forName: NSWorkspace.didMountNotification,
                object: nil,
                queue: .main
            ) { _ in
                refreshVolumes()
            }
            NotificationCenter.default.addObserver(
                forName: NSWorkspace.didUnmountNotification,
                object: nil,
                queue: .main
            ) { _ in
                refreshVolumes()
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: Notification.Name("RunAllSyncsNotification"))) { _ in
            runAllSyncs()
        }
        .onReceive(NotificationCenter.default.publisher(for: Notification.Name("TriggerSyncNotification"))) { notification in
            if let taskId = notification.object as? UUID {
                if let task = tasks.first(where: { $0.id == taskId }) {
                    startSync(for: task)
                }
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: Notification.Name("PauseAllSyncsNotification"))) { _ in
            pauseAllSyncs()
        }
        .onReceive(NotificationCenter.default.publisher(for: Notification.Name("ShowPreferencesNotification"))) { _ in
            showingPreferences = true
        }
        .onReceive(NotificationCenter.default.publisher(for: Notification.Name("CheckForUpdatesNotification"))) { _ in
            // Handle updates if needed
        }
        .onReceive(NotificationCenter.default.publisher(for: Notification.Name("PopoverWillCloseNotification"))) { _ in
            showingAddTask = false
            editingTask = nil
            showingPreferences = false
        }
        .preferredColorScheme(preferredColorScheme)
    }
    
    // MARK: - Row Components
    
    @ViewBuilder
    private func taskRow(for dataModel: SyncTaskDataModel) -> some View {
        TaskRowView(
            dataModel: dataModel,
            activeStatus: activeSyncStatuses[dataModel.id],
            onStartSync: { startSync(for: dataModel) },
            onCancelSync: { cancelSync(for: dataModel) },
            onEdit: { editingTask = dataModel }
        )
    }
    
    @ViewBuilder
    private func historyView() -> some View {
        let historyItems = tasks.flatMap { dataModel -> [HistoryItem] in
            let domainTask = dataModel.toSyncTask()
            return domainTask.runs.map { run in
                HistoryItem(
                    id: run.id,
                    taskName: domainTask.name,
                    status: run.status,
                    message: run.message,
                    time: run.endTime ?? run.startTime
                )
            }
        }
        .sorted(by: { $0.time > $1.time })
        
        if historyItems.isEmpty {
            Spacer()
            VStack(spacing: 12) {
                Image(systemName: "clock")
                    .font(.system(size: 40))
                    .foregroundColor(.primary.opacity(0.2))
                Text(L10n.noTasks)
                    .font(.system(size: 13))
                    .foregroundColor(.primary.opacity(0.4))
            }
            Spacer()
        } else {
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 10) {
                    Text(L10n.recentHistory)
                        .font(.system(size: 11, weight: .bold))
                        .foregroundColor(.primary.opacity(0.4))
                        .padding(.horizontal, 4)
                    
                    ForEach(historyItems) { item in
                        HStack(spacing: 12) {
                            Circle()
                                .fill(statusColor(for: item.status))
                                .frame(width: 8, height: 8)
                            
                            VStack(alignment: .leading, spacing: 2) {
                                Text(item.taskName)
                                    .font(.system(size: 12, weight: .medium))
                                    .foregroundColor(.primary)
                                
                                Text(item.message ?? statusLabelText(for: item.status))
                                    .font(.system(size: 10))
                                    .foregroundColor(statusColor(for: item.status))
                                    .lineLimit(3)
                            }
                            
                            Spacer()
                            
                            HStack(spacing: 8) {
                                Text(item.time, style: .time)
                                    .font(.system(size: 10))
                                    .foregroundColor(.primary.opacity(0.4))
                                
                                HistoryCopyButton(
                                    action: { copyHistoryItemToClipboard(item) },
                                    tooltip: L10n.copyHistoryHelp
                                )
                            }
                        }
                        .padding(10)
                        .background(Color.primary.opacity(0.02))
                        .cornerRadius(6)
                    }
                }
                .padding(12)
            }
        }
    }

    
    // MARK: - Actions & Helpers
    

    
    private func openInFinder(forTask task: SyncTaskViewModel, isSource: Bool) {
        let path = isSource ? task.sourcePath : task.destinationPath
        let bookmarkData = isSource ? task.sourceBookmark : task.destinationBookmark
        
        var targetURL = URL(fileURLWithPath: path)
        var accessGranted = false
        
        if let bookmarkData = bookmarkData {
            var isStale = false
            if let resolved = try? URL(resolvingBookmarkData: bookmarkData, options: .withSecurityScope, relativeTo: nil, bookmarkDataIsStale: &isStale) {
                targetURL = resolved
                accessGranted = targetURL.startAccessingSecurityScopedResource()
            }
        }
        
        NSWorkspace.shared.open(targetURL)
        
        if accessGranted {
            targetURL.stopAccessingSecurityScopedResource()
        }
    }
    
    private func copyHistoryItemToClipboard(_ item: HistoryItem) {
        let formatter = DateFormatter()
        formatter.dateStyle = .medium
        formatter.timeStyle = .medium
        let timeStr = formatter.string(from: item.time)
        
        let statusStr = statusLabelText(for: item.status)
        let messageStr = item.message ?? ""
        
        let copyText = """
        [SyncTask History]
        Task Name: \(item.taskName)
        Status: \(statusStr)
        Time: \(timeStr)
        Details: \(messageStr)
        """
        
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        pasteboard.setString(copyText, forType: .string)
    }
    
    private func runAllSyncs() {
        for task in tasks where task.isEnabled && task.toSyncTask().lastRun?.status != .syncing {
            startSync(for: task)
        }
    }
    
    private func pauseAllSyncs() {
        for task in tasks where task.toSyncTask().lastRun?.status == .syncing {
            cancelSync(for: task)
        }
    }
    
    private func startSync(for taskDataModel: SyncTaskDataModel) {
        guard taskDataModel.isEnabled else { return }
        let syncTask = taskDataModel.toSyncTask()
        let taskId = taskDataModel.id
        
        // Update database immediately to set state to syncing
        taskDataModel.update(with: syncTask)
        try? modelContext.save()
        
        Task {
            await syncTask.run {
                DispatchQueue.main.async {
                    if let lastRun = syncTask.lastRun {
                        if lastRun.status == .syncing {
                            // During sync, update memory state only to avoid blocking DB writes
                            activeSyncStatuses[taskId] = (progress: lastRun.progress, message: lastRun.message ?? "", status: .syncing)
                        } else {
                            // On completion, clear memory state and save final state to db
                            activeSyncStatuses.removeValue(forKey: taskId)
                            taskDataModel.update(with: syncTask)
                            try? modelContext.save()
                        }
                    }
                }
            }
        }
    }
    
    private func cancelSync(for taskDataModel: SyncTaskDataModel) {
        let taskId = taskDataModel.id
        
        // Terminate the underlying rsync process
        SyncTask.cancel(taskId: taskId)
        
        // Immediately clear memory status
        activeSyncStatuses.removeValue(forKey: taskId)
        
        let syncTask = taskDataModel.toSyncTask()
        
        if let lastRun = syncTask.runs.last, lastRun.status == .syncing {
            lastRun.status = .stopped
            lastRun.endTime = Date()
            lastRun.message = L10n.statusStopped
        }
        
        taskDataModel.update(with: syncTask)
        try? modelContext.save()
    }
    
    // MARK: - Color and Icon Helpers
    
    private var footerStatusMessage: String {
        let domainTasks = tasks.map { $0.toSyncTask() }
        let syncingCount = domainTasks.filter { $0.lastRun?.status == .syncing }.count
        if syncingCount > 0 {
            return String(format: L10n.statusMessageSyncing, syncingCount)
        }
        let errorCount = domainTasks.filter { $0.lastRun?.status == .error }.count
        if errorCount > 0 {
            return String(format: L10n.statusMessageErrors, errorCount)
        }
        return L10n.statusMessageAllSynced
    }
    
    private func statusGradient(for status: SyncRunStatus) -> LinearGradient {
        switch status {
        case .syncing:
            return LinearGradient(colors: [Color.blue, Color.cyan], startPoint: .topLeading, endPoint: .bottomTrailing)
        case .success:
            return LinearGradient(colors: [Color.green, Color(red: 0.1, green: 0.8, blue: 0.5)], startPoint: .topLeading, endPoint: .bottomTrailing)
        case .error:
            return LinearGradient(colors: [Color.red, Color.orange], startPoint: .topLeading, endPoint: .bottomTrailing)
        case .idle:
            return LinearGradient(colors: [Color.gray.opacity(0.6), Color.gray.opacity(0.3)], startPoint: .topLeading, endPoint: .bottomTrailing)
        case .stopped:
            return LinearGradient(colors: [Color.gray.opacity(0.5), Color.gray.opacity(0.2)], startPoint: .topLeading, endPoint: .bottomTrailing)
        case .pending:
            return LinearGradient(colors: [Color.orange.opacity(0.8), Color.yellow.opacity(0.6)], startPoint: .topLeading, endPoint: .bottomTrailing)
        }
    }
    
    private func statusIconName(for status: SyncRunStatus) -> String {
        switch status {
        case .success:
            return "checkmark"
        case .error:
            return "exclamationmark.triangle"
        case .stopped:
            return "stop.fill"
        case .pending:
            return "hourglass"
        default: // Idle / Syncing
            return "folder"
        }
    }
    
    private func statusColor(for status: SyncRunStatus) -> Color {
        switch status {
        case .success:
            return Color.green.opacity(0.8)
        case .error:
            return Color.red.opacity(0.8)
        case .stopped:
            return Color.gray.opacity(0.8)
        case .pending:
            return Color.orange.opacity(0.8)
        default:
            return Color.primary.opacity(0.4)
        }
    }
    
    private func statusLabelText(for status: SyncRunStatus) -> String {
        switch status {
        case .success:
            return L10n.statusSuccess
        case .error:
            return L10n.statusError
        case .stopped:
            return L10n.statusStopped
        case .pending:
            return L10n.statusPending
        default:
            return L10n.statusIdle
        }
    }
    
    private func truncatePath(_ path: String) -> String {
        let url = URL(fileURLWithPath: path)
        if url.pathComponents.count > 2 {
            let last = url.lastPathComponent
            let prev = url.deletingLastPathComponent().lastPathComponent
            return ".../\(prev)/\(last)"
        }
        return path
    }
    

    
    private func triggerTypeBadgeText(for type: SyncTriggerType) -> String {
        switch type {
        case .device:
            return L10n.triggerDevice
        case .realtime:
            return L10n.triggerRealtime
        case .interval:
            return L10n.triggerSchedule
        case .manual:
            return L10n.triggerManual
        }
    }
    
    private func refreshVolumes() {
        let keys: [URLResourceKey] = [.volumeNameKey, .volumeIsRemovableKey, .volumeIsEjectableKey]
        let fm = FileManager.default
        guard let urls = fm.mountedVolumeURLs(includingResourceValuesForKeys: keys, options: [.skipHiddenVolumes]) else {
            self.detectedVolumes = []
            return
        }
        
        var list: [VolumeInfo] = []
        for url in urls {
            let path = url.path
            let name = (try? url.resourceValues(forKeys: [.volumeNameKey]).volumeName) ?? url.lastPathComponent
            let isRemovable = (try? url.resourceValues(forKeys: [.volumeIsRemovableKey]).volumeIsRemovable) ?? false
            let isEjectable = (try? url.resourceValues(forKeys: [.volumeIsEjectableKey]).volumeIsEjectable) ?? false
            
            if path != "/" && (isRemovable || isEjectable || path.hasPrefix("/Volumes/")) {
                list.append(VolumeInfo(name: name, path: path, isExternal: true))
            }
        }
        self.detectedVolumes = list
    }
}

struct VolumeInfo: Identifiable, Hashable {
    let id = UUID()
    let name: String
    let path: String
    let isExternal: Bool
}

struct HistoryItem: Identifiable {
    let id: UUID
    let taskName: String
    let status: SyncRunStatus
    let message: String?
    let time: Date
}

struct TaskPathRow: View {
    let label: String
    let icon: String
    let path: String
    let truncatedPath: String
    
    @State private var isHovered = false
    @State private var justCopied = false
    
    var body: some View {
        HStack(spacing: 4) {
            Text(label)
                .font(.system(size: 8, weight: .bold))
                .foregroundColor(.primary.opacity(0.3))
                .frame(width: 32, alignment: .leading)
            
            Image(systemName: justCopied ? "checkmark" : icon)
                .font(.system(size: 9))
                .foregroundColor(justCopied ? .green : (isHovered ? .primary.opacity(0.9) : .primary.opacity(0.5)))
                .frame(width: 12, alignment: .center)
            
            Text(justCopied ? L10n.copied : truncatedPath)
                .foregroundColor(justCopied ? .green : (isHovered ? .primary.opacity(0.9) : .primary.opacity(0.5)))
        }
        .contentShape(Rectangle())
        .help(justCopied ? L10n.copied : path)
        .onHover { hovering in
            isHovered = hovering
            if hovering {
                NSCursor.pointingHand.push()
            } else {
                NSCursor.pop()
            }
        }
        .onTapGesture {
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(path, forType: .string)
            
            withAnimation(.spring(response: 0.2, dampingFraction: 0.7)) {
                justCopied = true
            }
            
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) {
                withAnimation(.easeOut(duration: 0.2)) {
                    justCopied = false
                }
            }
        }
        .animation(.easeInOut(duration: 0.15), value: isHovered)
    }
}

struct TaskRowView: View {
    @Environment(\.modelContext) private var modelContext
    let dataModel: SyncTaskDataModel
    let activeStatus: (progress: Double, message: String, status: SyncRunStatus)?
    
    let onStartSync: () -> Void
    let onCancelSync: () -> Void
    let onEdit: () -> Void
    
    @State private var isHovering = false
    @State private var isHoveringEllipsis = false
    @State private var isHoveringStart = false
    @State private var isHoveringCancel = false
    @State private var showingDeleteConfirm = false
    @State private var isHoveringConfirmDelete = false
    @State private var isHoveringCancelDelete = false
    
    var body: some View {
        let task: SyncTaskViewModel = {
            let domain = dataModel.toSyncTask()
            let vm = SyncTaskViewModel(from: domain)
            if let active = activeStatus {
                vm.status = active.status
                vm.progress = active.progress
                vm.statusMessage = active.message
            }
            return vm
        }()
        
        HStack(spacing: 12) {
            // Gradient Icon
            RoundedRectangle(cornerRadius: 10)
                .fill(statusGradient(for: task.status))
                .frame(width: 40, height: 40)
                .overlay(
                    Group {
                        if task.status == .syncing {
                            ProgressView()
                                .progressViewStyle(.circular)
                                .scaleEffect(0.8)
                                .brightness(1.0)
                        } else {
                            Image(systemName: statusIconName(for: task.status))
                                .font(.system(size: 18, weight: .bold))
                                .foregroundColor(.white)
                        }
                    }
                )
            
            VStack(alignment: .leading, spacing: 4) {
                // Task Name
                Text(task.name)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundColor(.primary)
                
                // Badges (Trigger and Status)
                HStack(spacing: 6) {
                    Text(triggerTypeBadgeText(for: task.triggerType))
                        .font(.system(size: 9, weight: .bold))
                        .foregroundColor(.blue.opacity(0.8))
                        .padding(.horizontal, 4)
                        .padding(.vertical, 1)
                        .background(Color.blue.opacity(0.15))
                        .cornerRadius(3)
                    
                    if !task.isEnabled {
                        Text(L10n.statusDisabled)
                            .font(.system(size: 9, weight: .bold))
                            .foregroundColor(.primary.opacity(0.4))
                            .padding(.horizontal, 4)
                            .padding(.vertical, 1)
                            .background(Color.primary.opacity(0.1))
                            .cornerRadius(3)
                    }
                }
                
                // Paths display (vertical layout)
                VStack(alignment: .leading, spacing: 3) {
                    TaskPathRow(label: L10n.labelSource, icon: "folder", path: task.sourcePath, truncatedPath: truncatePath(task.sourcePath))
                    TaskPathRow(label: L10n.labelDestination, icon: "folder.badge.gearshape", path: task.destinationPath, truncatedPath: truncatePath(task.destinationPath))
                }
                .font(.system(size: 9))
                
                // Status message or Sync progress
                if task.status == .syncing {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(task.statusMessage ?? L10n.statusSyncing)
                            .font(.system(size: 10))
                            .foregroundColor(.blue)
                            .lineLimit(3)
                        
                        GeometryReader { geometry in
                            ZStack(alignment: .leading) {
                                RoundedRectangle(cornerRadius: 1)
                                    .fill(Color.primary.opacity(0.1))
                                    .frame(height: 3)
                                
                                RoundedRectangle(cornerRadius: 1)
                                    .fill(Color.blue)
                                    .frame(width: geometry.size.width * CGFloat(task.progress), height: 3)
                            }
                        }
                        .frame(height: 3)
                    }
                    .padding(.top, 2)
                } else {
                    HStack(spacing: 4) {
                        Text(task.statusMessage ?? statusLabelText(for: task.status))
                            .lineLimit(3)
                        if let lastSynced = task.lastSynced {
                            Text("•")
                            Text("\(lastSynced, style: .relative)\(L10n.agoSuffix)")
                        }
                    }
                    .font(.system(size: 10))
                    .foregroundColor(statusColor(for: task.status))
                }
            }
            
            Spacer()
            
            // Actions
            if showingDeleteConfirm {
                HStack(spacing: 6) {
                    // Cancel Button
                    Button(action: {
                        withAnimation(.spring(response: 0.25, dampingFraction: 0.8)) {
                            showingDeleteConfirm = false
                        }
                    }) {
                        Text(L10n.cancel)
                            .font(.system(size: 10, weight: .medium))
                            .foregroundColor(.primary.opacity(isHoveringCancelDelete ? 0.9 : 0.6))
                            .padding(.horizontal, 8)
                            .padding(.vertical, 3)
                            .background(
                                RoundedRectangle(cornerRadius: 4)
                                    .fill(isHoveringCancelDelete ? Color.primary.opacity(0.12) : Color.primary.opacity(0.04))
                            )
                            .overlay(
                                RoundedRectangle(cornerRadius: 4)
                                    .stroke(Color.primary.opacity(isHoveringCancelDelete ? 0.2 : 0.08), lineWidth: 0.5)
                            )
                    }
                    .buttonStyle(.plain)
                    .onHover { hovering in
                        isHoveringCancelDelete = hovering
                    }
                    
                    // Delete Confirm Button
                    Button(action: {
                        withAnimation {
                            modelContext.delete(dataModel)
                            try? modelContext.save()
                        }
                    }) {
                        Text(L10n.menuDelete)
                            .font(.system(size: 10, weight: .bold))
                            .foregroundColor(.white)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 3)
                            .background(
                                RoundedRectangle(cornerRadius: 4)
                                    .fill(isHoveringConfirmDelete ? Color.red : Color.red.opacity(0.8))
                            )
                    }
                    .buttonStyle(.plain)
                    .onHover { hovering in
                        isHoveringConfirmDelete = hovering
                    }
                }
                .transition(.move(edge: .trailing).combined(with: .opacity))
            } else {
                HStack(spacing: 4) {
                    // Play / Pause Sync
                    if task.status == .syncing {
                        Button(action: onCancelSync) {
                            Image(systemName: "stop.fill")
                                .font(.system(size: 11))
                                .foregroundColor(isHoveringCancel ? .red : .red.opacity(0.8))
                                .frame(width: 20, height: 20)
                                .background(
                                    RoundedRectangle(cornerRadius: 4)
                                        .fill(isHoveringCancel ? Color.primary.opacity(0.15) : Color.primary.opacity(0.04))
                                )
                                .overlay(
                                    RoundedRectangle(cornerRadius: 4)
                                        .stroke(Color.primary.opacity(isHoveringCancel ? 0.25 : 0.08), lineWidth: 0.5)
                                )
                        }
                        .buttonStyle(.plain)
                        .help(L10n.stopSync)
                        .onHover { hovering in
                            withAnimation(.easeOut(duration: 0.15)) {
                                isHoveringCancel = hovering
                            }
                        }
                    } else {
                        Button(action: onStartSync) {
                            Image(systemName: "arrow.triangle.2.circlepath")
                                .font(.system(size: 11))
                                .foregroundColor(task.isEnabled ? (isHoveringStart ? .green : .green.opacity(0.8)) : .gray.opacity(0.4))
                                .frame(width: 20, height: 20)
                                .background(
                                    RoundedRectangle(cornerRadius: 4)
                                        .fill(task.isEnabled ? (isHoveringStart ? Color.primary.opacity(0.15) : Color.primary.opacity(0.04)) : Color.clear)
                                )
                                .overlay(
                                    RoundedRectangle(cornerRadius: 4)
                                        .stroke(Color.primary.opacity(task.isEnabled ? (isHoveringStart ? 0.25 : 0.08) : 0.04), lineWidth: 0.5)
                                )
                        }
                        .buttonStyle(.plain)
                        .help(L10n.syncNow)
                        .disabled(!task.isEnabled)
                        .onHover { hovering in
                            if task.isEnabled {
                                withAnimation(.easeOut(duration: 0.15)) {
                                    isHoveringStart = hovering
                                }
                            }
                        }
                    }
                    
                    // Context Menu Option Button (Three dots)
                    Menu {
                        Button(L10n.menuRunSync) {
                            onStartSync()
                        }
                        .disabled(!task.isEnabled)
                        
                        Button(task.isEnabled ? L10n.menuToggleDisable : L10n.menuToggleEnable) {
                            dataModel.isEnabled.toggle()
                            try? modelContext.save()
                        }
                        
                        Divider()
                        
                        Button(L10n.menuOpenSource) {
                            openInFinder(forTask: task, isSource: true)
                        }
                        Button(L10n.menuOpenDestination) {
                            openInFinder(forTask: task, isSource: false)
                        }
                        
                        Divider()
                        
                        Button(L10n.menuEdit) {
                            onEdit()
                        }
                        Button(L10n.menuDelete, role: .destructive) {
                            withAnimation(.spring(response: 0.25, dampingFraction: 0.8)) {
                                showingDeleteConfirm = true
                            }
                        }
                    } label: {
                        Image(systemName: "ellipsis")
                            .font(.system(size: 10))
                            .foregroundColor(isHoveringEllipsis ? .primary : .primary.opacity(0.4))
                            .frame(width: 20, height: 20)
                            .background(
                                RoundedRectangle(cornerRadius: 4)
                                    .fill(isHoveringEllipsis ? Color.primary.opacity(0.15) : Color.primary.opacity(0.04))
                            )
                            .overlay(
                                RoundedRectangle(cornerRadius: 4)
                                    .stroke(Color.primary.opacity(isHoveringEllipsis ? 0.25 : 0.08), lineWidth: 0.5)
                            )
                    }
                    .menuStyle(.borderlessButton)
                    .menuIndicator(.hidden)
                    .frame(width: 20, height: 20)
                    .buttonStyle(.plain)
                    .help(L10n.moreOptions)
                    .onHover { hovering in
                        withAnimation(.easeOut(duration: 0.15)) {
                            isHoveringEllipsis = hovering
                        }
                    }
                }
                .transition(.move(edge: .leading).combined(with: .opacity))
            }
        }
        .padding(10)
        .background(
            RoundedRectangle(cornerRadius: 8)
                .fill(isHovering ? Color.primary.opacity(0.06) : Color.primary.opacity(0.03))
                .overlay(
                    RoundedRectangle(cornerRadius: 8)
                        .stroke(Color.primary.opacity(0.05), lineWidth: 1)
                )
        )
        .onHover { hovering in
            withAnimation(.easeOut(duration: 0.15)) {
                isHovering = hovering
            }
        }
    }
    
    // MARK: - Local Helpers
    
    private func statusGradient(for status: SyncRunStatus) -> LinearGradient {
        switch status {
        case .syncing:
            return LinearGradient(colors: [Color.blue, Color.cyan], startPoint: .topLeading, endPoint: .bottomTrailing)
        case .success:
            return LinearGradient(colors: [Color.green, Color(red: 0.1, green: 0.8, blue: 0.5)], startPoint: .topLeading, endPoint: .bottomTrailing)
        case .error:
            return LinearGradient(colors: [Color.red, Color.orange], startPoint: .topLeading, endPoint: .bottomTrailing)
        case .idle:
            return LinearGradient(colors: [Color.gray.opacity(0.6), Color.gray.opacity(0.3)], startPoint: .topLeading, endPoint: .bottomTrailing)
        case .stopped:
            return LinearGradient(colors: [Color.gray.opacity(0.5), Color.gray.opacity(0.2)], startPoint: .topLeading, endPoint: .bottomTrailing)
        case .pending:
            return LinearGradient(colors: [Color.orange.opacity(0.8), Color.yellow.opacity(0.6)], startPoint: .topLeading, endPoint: .bottomTrailing)
        }
    }
    
    private func statusIconName(for status: SyncRunStatus) -> String {
        switch status {
        case .success:
            return "checkmark"
        case .error:
            return "exclamationmark.triangle"
        case .stopped:
            return "stop.fill"
        case .pending:
            return "hourglass"
        default:
            return "folder"
        }
    }
    
    private func statusColor(for status: SyncRunStatus) -> Color {
        switch status {
        case .success:
            return Color.green.opacity(0.8)
        case .error:
            return Color.red.opacity(0.8)
        case .stopped:
            return Color.gray.opacity(0.8)
        case .pending:
            return Color.orange.opacity(0.8)
        default:
            return Color.primary.opacity(0.4)
        }
    }
    
    private func statusLabelText(for status: SyncRunStatus) -> String {
        switch status {
        case .success:
            return L10n.statusSuccess
        case .error:
            return L10n.statusError
        case .stopped:
            return L10n.statusStopped
        case .pending:
            return L10n.statusPending
        default:
            return L10n.statusIdle
        }
    }
    
    private func truncatePath(_ path: String) -> String {
        let url = URL(fileURLWithPath: path)
        if url.pathComponents.count > 2 {
            let last = url.lastPathComponent
            let prev = url.deletingLastPathComponent().lastPathComponent
            return ".../\(prev)/\(last)"
        }
        return path
    }
    
    private func triggerTypeBadgeText(for type: SyncTriggerType) -> String {
        switch type {
        case .device:
            return L10n.triggerDevice
        case .realtime:
            return L10n.triggerRealtime
        case .interval:
            return L10n.triggerSchedule
        case .manual:
            return L10n.triggerManual
        }
    }
    
    private func openInFinder(forTask task: SyncTaskViewModel, isSource: Bool) {
        let path = isSource ? task.sourcePath : task.destinationPath
        let bookmarkData = isSource ? task.sourceBookmark : task.destinationBookmark
        
        var targetURL = URL(fileURLWithPath: path)
        var accessGranted = false
        
        if let bookmarkData = bookmarkData {
            var isStale = false
            if let resolved = try? URL(resolvingBookmarkData: bookmarkData, options: .withSecurityScope, relativeTo: nil, bookmarkDataIsStale: &isStale) {
                targetURL = resolved
                accessGranted = targetURL.startAccessingSecurityScopedResource()
            }
        }
        
        NSWorkspace.shared.open(targetURL)
        
        if accessGranted {
            targetURL.stopAccessingSecurityScopedResource()
        }
    }
}

struct HistoryCopyButton: View {
    let action: () -> Void
    let tooltip: String
    
    @State private var isHovered = false
    
    var body: some View {
        Button(action: action) {
            Image(systemName: "doc.on.doc")
                .font(.system(size: 9))
                .foregroundColor(isHovered ? .primary : .primary.opacity(0.4))
                .frame(width: 18, height: 18)
                .background(
                    RoundedRectangle(cornerRadius: 4)
                        .fill(isHovered ? Color.primary.opacity(0.12) : Color.primary.opacity(0.04))
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 4)
                        .stroke(Color.primary.opacity(isHovered ? 0.2 : 0.08), lineWidth: 0.5)
                )
                .help(tooltip) // Add help tooltip to the image element inside plain button style to ensure it triggers correctly on macOS
        }
        .buttonStyle(.plain)
        .help(tooltip)
        .onHover { hovering in
            withAnimation(.easeOut(duration: 0.15)) {
                isHovered = hovering
            }
        }
    }
}

#Preview {
    ContentView()
        .modelContainer(for: SyncTaskDataModel.self, inMemory: true)
}
