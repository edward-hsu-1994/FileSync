//
//  TaskFormView.swift
//  FileSync
//
//  Created by Edward Hsu on 2026/6/17.
//

import SwiftUI
import AppKit

struct TaskFormView: View {
    let title: String
    @Environment(VolumeMonitor.self) private var volumeMonitor

    private var task: SyncTask?

    @State private var taskName: String
    @State private var sourcePath: String
    @State private var destinationPath: String
    @State private var triggerType: SyncTriggerType
    @State private var triggerDevicePath: String
    @State private var triggerInterval: Int
    @State private var isIncremental: Bool
    @State private var isEnabled: Bool

    // Security-scoped bookmarks and their associated paths
    @State private var sourceBookmark: Data?
    @State private var destinationBookmark: Data?
    @State private var bookmarkedSourcePath: String?
    @State private var bookmarkedDestinationPath: String?

    var onSave: (SyncTask) -> Void
    var onCancel: () -> Void

    init(
        title: String,
        task: SyncTask? = nil,
        onSave: @escaping (SyncTask) -> Void,
        onCancel: @escaping () -> Void
    ) {
        self.title = title
        self.task = task
        self.onSave = onSave
        self.onCancel = onCancel

        _taskName = State(initialValue: task?.name ?? "")
        _sourcePath = State(initialValue: task?.sourcePath.path ?? "")
        _destinationPath = State(initialValue: task?.targetPath.path ?? "")
        _triggerType = State(initialValue: task?.trigger.type ?? .manual)

        let initialDevicePath: String
        if let deviceTrigger = task?.trigger as? DeviceTrigger {
            initialDevicePath = deviceTrigger.devicePath
        } else {
            initialDevicePath = ""
        }
        _triggerDevicePath = State(initialValue: initialDevicePath)

        let initialInterval: Int
        if let intervalTrigger = task?.trigger as? IntervalTrigger {
            initialInterval = intervalTrigger.interval
        } else {
            initialInterval = 5
        }
        _triggerInterval = State(initialValue: initialInterval)

        _isIncremental = State(initialValue: task?.config.isIncremental ?? true)
        _isEnabled = State(initialValue: task?.isEnabled ?? true)

        _sourceBookmark = State(initialValue: task?.sourcePath.bookmark)
        _destinationBookmark = State(initialValue: task?.targetPath.bookmark)
        _bookmarkedSourcePath = State(initialValue: task?.sourcePath.path)
        _bookmarkedDestinationPath = State(initialValue: task?.targetPath.path)
    }

    private var trimmedTaskName: String {
        TaskValidation.trimmedTaskName(taskName)
    }

    private var isDevicePathValid: Bool {
        if triggerType != .device { return true }
        return TaskValidation.isDevicePathValid(
            triggerDevicePath: triggerDevicePath,
            sourcePath: sourcePath,
            destinationPath: destinationPath
        )
    }

    private var isPathDifferent: Bool {
        TaskValidation.isPathDifferent(
            sourcePath: sourcePath,
            destinationPath: destinationPath
        )
    }

    private var isFormValid: Bool {
        guard !trimmedTaskName.isEmpty,
              !sourcePath.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              !destinationPath.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            return false
        }
        return isDevicePathValid && isPathDifferent
    }

    private func chooseFolder(completion: @escaping @MainActor (URL) -> Void) {
        NSApp.activate(ignoringOtherApps: true)
        let panel = NSOpenPanel()

        // Ensure panel floats above the popover window by setting its level higher
        if let keyWindow = NSApp.keyWindow {
            panel.level = NSWindow.Level(rawValue: keyWindow.level.rawValue + 1)
        } else {
            panel.level = .statusBar
        }

        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = false
        panel.title = L10n.selectFolderTitle
        panel.begin { response in
            if response == .OK, let url = panel.url {
                Task { @MainActor in
                    completion(url)
                }
            }
            NSApp.activate(ignoringOtherApps: true)
        }
        panel.orderFrontRegardless()
    }

    var body: some View {
        VStack(spacing: 12) {
            Text(title)
                .font(.system(size: 14, weight: .bold))
                .foregroundColor(.primary)
                .padding(.top, 12)

            ScrollView {
                VStack(alignment: .leading, spacing: 10) {
                // 1. Task Name
                VStack(alignment: .leading, spacing: 2) {
                    Text(L10n.taskName)
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundColor(.primary.opacity(0.6))

                    TextField(L10n.taskNamePlaceholder, text: $taskName)
                        .textFieldStyle(.roundedBorder)
                }

                // 2. Trigger Option
                VStack(alignment: .leading, spacing: 2) {
                    Text(L10n.triggerType)
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundColor(.primary.opacity(0.6))

                    Picker("", selection: $triggerType) {
                        Text(L10n.triggerManual).tag(SyncTriggerType.manual)
                        Text(L10n.triggerDevice).tag(SyncTriggerType.device)
                        Text(L10n.triggerRealtime).tag(SyncTriggerType.realtime)
                        Text(L10n.triggerSchedule).tag(SyncTriggerType.interval)
                    }
                    .labelsHidden()
                    .buttonSizing(.flexible)
                }

                // Conditional Trigger Settings (Volume or Frequency)
                if triggerType == .device {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(L10n.detectedVolumes)
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundColor(.primary.opacity(0.6))

                        HStack(spacing: 8) {
                            Picker("", selection: $triggerDevicePath) {
                                Text(L10n.selectVolumePlaceholder).tag("")
                                if !triggerDevicePath.isEmpty && !volumeMonitor.volumes.contains(where: { $0.path == triggerDevicePath }) {
                                    Text(triggerDevicePath).tag(triggerDevicePath)
                                }
                                ForEach(volumeMonitor.volumes) { vol in
                                    Text("\(vol.name) (\(vol.path))").tag(vol.path)
                                }
                            }
                            .labelsHidden()
                            .buttonSizing(.flexible)

                            HoverIconButton(
                                systemImage: "arrow.clockwise",
                                iconFontSize: 9,
                                buttonSize: 20,
                                baseColor: .primary.opacity(0.5),
                                hoverColor: .primary,
                                baseBackgroundColor: .primary.opacity(0.04),
                                hoverBackgroundColor: .primary.opacity(0.12),
                                baseBorderColor: .primary.opacity(0.08),
                                hoverBorderColor: .primary.opacity(0.2),
                                tooltip: L10n.refreshVolumesTooltip
                            ) {
                                volumeMonitor.refresh()
                            }
                        }

                        Text(L10n.triggerDeviceError)
                            .font(.system(size: 9))
                            .foregroundColor(isDevicePathValid ? .primary.opacity(0.4) : .red.opacity(0.8))
                    }
                } else if triggerType == .interval {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(L10n.triggerFrequency)
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundColor(.primary.opacity(0.6))

                        Picker("", selection: $triggerInterval) {
                            Text(String(format: L10n.minutesFormat, 5)).tag(5)
                            Text(String(format: L10n.minutesFormat, 15)).tag(15)
                            Text(String(format: L10n.minutesFormat, 30)).tag(30)
                            Text(String(format: L10n.hoursFormat, 1)).tag(60)
                            Text(String(format: L10n.hoursFormat, 12)).tag(720)
                            Text(String(format: L10n.hoursFormat, 24)).tag(1440)
                        }
                        .labelsHidden()
                        .buttonSizing(.flexible)
                    }
                }

                // 3. Source Path
                VStack(alignment: .leading, spacing: 2) {
                    Text(L10n.sourceFolder)
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundColor(.primary.opacity(0.6))

                    HStack {
                        TextField(L10n.sourceFolderPlaceholder, text: $sourcePath)
                            .textFieldStyle(.roundedBorder)
                            .onChange(of: sourcePath) { _, newValue in
                                sourceBookmark = TaskValidation.resolvedBookmarkAfterPathEdit(
                                    newPath: newValue,
                                    bookmarkedPath: bookmarkedSourcePath,
                                    currentBookmark: sourceBookmark
                                )
                                if sourceBookmark == nil {
                                    bookmarkedSourcePath = nil
                                }
                            }

                        Button(L10n.browse) {
                            chooseFolder { url in
                                do {
                                    let bookmark = try url.bookmarkData(
                                        options: .withSecurityScope,
                                        includingResourceValuesForKeys: nil,
                                        relativeTo: nil
                                    )
                                    self.sourceBookmark = bookmark
                                    self.bookmarkedSourcePath = url.path
                                } catch {
                                    print("Failed to create source bookmark: \(error)")
                                    self.sourceBookmark = nil
                                    self.bookmarkedSourcePath = nil
                                }
                                self.sourcePath = url.path
                                if TaskValidation.trimmedTaskName(self.taskName).isEmpty {
                                    self.taskName = url.lastPathComponent + " Sync"
                                }
                            }
                        }
                    }
                }

                // 4. Destination Path
                VStack(alignment: .leading, spacing: 2) {
                    Text(L10n.destinationFolder)
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundColor(.primary.opacity(0.6))

                    HStack {
                        TextField(L10n.destinationFolderPlaceholder, text: $destinationPath)
                            .textFieldStyle(.roundedBorder)
                            .onChange(of: destinationPath) { _, newValue in
                                destinationBookmark = TaskValidation.resolvedBookmarkAfterPathEdit(
                                    newPath: newValue,
                                    bookmarkedPath: bookmarkedDestinationPath,
                                    currentBookmark: destinationBookmark
                                )
                                if destinationBookmark == nil {
                                    bookmarkedDestinationPath = nil
                                }
                            }

                        Button(L10n.browse) {
                            chooseFolder { url in
                                do {
                                    let bookmark = try url.bookmarkData(
                                        options: .withSecurityScope,
                                        includingResourceValuesForKeys: nil,
                                        relativeTo: nil
                                    )
                                    self.destinationBookmark = bookmark
                                    self.bookmarkedDestinationPath = url.path
                                } catch {
                                    print("Failed to create destination bookmark: \(error)")
                                    self.destinationBookmark = nil
                                    self.bookmarkedDestinationPath = nil
                                }
                                self.destinationPath = url.path
                                if TaskValidation.trimmedTaskName(self.taskName).isEmpty {
                                    self.taskName = url.lastPathComponent + " Sync"
                                }
                            }
                        }
                    }

                    if !isPathDifferent {
                        Text(L10n.pathSameError)
                            .font(.system(size: 9))
                            .foregroundColor(.red.opacity(0.8))
                    }
                }

                // 5. Incremental Sync Checkbox
                VStack(alignment: .leading, spacing: 3) {
                    Toggle(L10n.incrementalSync, isOn: $isIncremental)
                        .toggleStyle(.checkbox)

                    if !isIncremental {
                        Text(L10n.nonIncrementalWarning)
                            .font(.system(size: 9))
                            .foregroundColor(.orange)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .padding(.top, 4)

                // 6. Enable Status Toggle
                Toggle(L10n.taskEnabled, isOn: $isEnabled)
                    .toggleStyle(.checkbox)
                    .padding(.top, 4)
            }
            .padding(.horizontal, 16)
            }

            Spacer()

            HStack(spacing: 12) {
                Button(L10n.cancel) {
                    onCancel()
                }
                .keyboardShortcut(.escape, modifiers: [])

                Button(L10n.save) {
                    let trigger: SyncTaskTrigger
                    switch triggerType {
                    case .manual:
                        trigger = ManualTrigger()
                    case .device:
                        trigger = DeviceTrigger(devicePath: triggerDevicePath)
                    case .realtime:
                        trigger = RealtimeTrigger()
                    case .interval:
                        trigger = IntervalTrigger(interval: triggerInterval)
                    }

                    let source = SyncTaskPath(path: sourcePath, bookmark: sourceBookmark)
                    let target = SyncTaskPath(path: destinationPath, bookmark: destinationBookmark)
                    let config = SyncTaskConfig(isIncremental: isIncremental)

                    let syncTask = SyncTask(
                        id: task?.id ?? UUID(),
                        name: trimmedTaskName,
                        sourcePath: source,
                        targetPath: target,
                        isEnabled: isEnabled,
                        trigger: trigger,
                        config: config,
                        runs: task?.runs ?? []
                    )

                    onSave(syncTask)
                }
                .disabled(!isFormValid)
                .keyboardShortcut(.defaultAction)
            }
            .padding(.horizontal, 16)
            .padding(.bottom, 12)
        }
        .frame(width: 420, height: triggerType == .device || triggerType == .interval ? 460 : 410)
        .background(VisualEffectView())
        .applyAppAppearance()
        .onAppear {
            volumeMonitor.refresh()
        }
    }
}

#Preview {
    TaskFormView(
        title: L10n.addSyncTask,
        onSave: { _ in },
        onCancel: {}
    )
    .environment(VolumeMonitor(startObserving: false))
}
