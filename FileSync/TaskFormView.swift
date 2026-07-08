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
    @Binding var detectedVolumes: [VolumeInfo]
    @AppStorage("AppAppearance") private var appAppearance: String = "system"
    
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
    
    private var task: SyncTask?
    
    @State private var taskName: String
    @State private var sourcePath: String
    @State private var destinationPath: String
    @State private var triggerType: SyncTriggerType
    @State private var triggerDevicePath: String
    @State private var triggerInterval: Int
    @State private var isIncremental: Bool
    @State private var isEnabled: Bool
    
    // For volume validation
    @State private var selectedVolumePath: String
    
    // Security-scoped bookmarks
    @State private var sourceBookmark: Data?
    @State private var destinationBookmark: Data?
    
    var onSave: (SyncTask) -> Void
    var onCancel: () -> Void
    
    init(
        title: String,
        task: SyncTask? = nil,
        detectedVolumes: Binding<[VolumeInfo]>,
        onSave: @escaping (SyncTask) -> Void,
        onCancel: @escaping () -> Void
    ) {
        self.title = title
        self.task = task
        self._detectedVolumes = detectedVolumes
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
        _selectedVolumePath = State(initialValue: initialDevicePath)
        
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
    }
    
    private var isDevicePathValid: Bool {
        if triggerType != .device { return true }
        guard !triggerDevicePath.isEmpty else { return false }
        
        let srcURL = URL(fileURLWithPath: sourcePath).standardized
        let destURL = URL(fileURLWithPath: destinationPath).standardized
        let devURL = URL(fileURLWithPath: triggerDevicePath).standardized
        
        let isSourceOnDevice = srcURL.path == devURL.path || srcURL.path.hasPrefix(devURL.path + "/")
        let isDestOnDevice = destURL.path == devURL.path || destURL.path.hasPrefix(devURL.path + "/")
        
        return isSourceOnDevice || isDestOnDevice
    }
    
    private var isPathDifferent: Bool {
        guard !sourcePath.isEmpty && !destinationPath.isEmpty else { return true }
        let srcURL = URL(fileURLWithPath: sourcePath).standardized
        let destURL = URL(fileURLWithPath: destinationPath).standardized
        return srcURL.path != destURL.path
    }
    
    private var isFormValid: Bool {
        if taskName.isEmpty || sourcePath.isEmpty || destinationPath.isEmpty {
            return false
        }
        return isDevicePathValid && isPathDifferent
    }
    
    private func chooseFolder(completion: @escaping (URL) -> Void) {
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
                completion(url)
            }
            NSApp.activate(ignoringOtherApps: true)
        }
        panel.orderFrontRegardless()
    }
    
    private func refreshDetectedVolumes() {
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
    
    var body: some View {
        VStack(spacing: 12) {
            Text(title)
                .font(.system(size: 14, weight: .bold))
                .foregroundColor(.primary)
                .padding(.top, 12)
            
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
                                ForEach(detectedVolumes) { vol in
                                    Text("\(vol.name) (\(vol.path))").tag(vol.path)
                                }
                            }
                            .labelsHidden()
                            .buttonSizing(.flexible)
                            .onChange(of: triggerDevicePath) { oldValue, newValue in
                                selectedVolumePath = newValue
                            }
                            
                            RefreshVolumesButton(action: refreshDetectedVolumes, tooltip: L10n.refreshVolumesTooltip)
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
                        
                        Button(L10n.browse) {
                            chooseFolder { url in
                                self.sourcePath = url.path
                                do {
                                    self.sourceBookmark = try url.bookmarkData(
                                        options: .withSecurityScope,
                                        includingResourceValuesForKeys: nil,
                                        relativeTo: nil
                                    )
                                } catch {
                                    print("Failed to create source bookmark: \(error)")
                                }
                                if self.taskName.isEmpty {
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
                        
                        Button(L10n.browse) {
                            chooseFolder { url in
                                self.destinationPath = url.path
                                do {
                                    self.destinationBookmark = try url.bookmarkData(
                                        options: .withSecurityScope,
                                        includingResourceValuesForKeys: nil,
                                        relativeTo: nil
                                    )
                                } catch {
                                    print("Failed to create destination bookmark: \(error)")
                                }
                                if self.taskName.isEmpty {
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
                Toggle(L10n.incrementalSync, isOn: $isIncremental)
                    .toggleStyle(.checkbox)
                    .padding(.top, 4)
                
                // 6. Enable Status Toggle
                Toggle(L10n.taskEnabled, isOn: $isEnabled)
                    .toggleStyle(.checkbox)
                    .padding(.top, 4)
            }
            .padding(.horizontal, 16)
            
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
                        name: taskName,
                        sourcePath: source,
                        targetPath: target,
                        isEnabled: isEnabled,
                        trigger: trigger,
                        config: config
                    )
                    
                    // If editing, preserve the previous runs history if any
                    if let previousTask = task {
                        syncTask.runs = previousTask.runs
                    }
                    
                    onSave(syncTask)
                }
                .disabled(!isFormValid)
                .keyboardShortcut(.defaultAction)
            }
            .padding(.horizontal, 16)
            .padding(.bottom, 12)
        }
        .frame(width: 420, height: triggerType == .device || triggerType == .interval ? 430 : 380)
        .background(VisualEffectView())
        .preferredColorScheme(preferredColorScheme)
    }
}

struct RefreshVolumesButton: View {
    let action: () -> Void
    let tooltip: String
    
    @State private var isHovered = false
    
    var body: some View {
        Button(action: action) {
            Image(systemName: "arrow.clockwise")
                .font(.system(size: 9))
                .foregroundColor(isHovered ? .primary : .primary.opacity(0.5))
                .frame(width: 20, height: 20)
                .background(
                    RoundedRectangle(cornerRadius: 4)
                        .fill(isHovered ? Color.primary.opacity(0.12) : Color.primary.opacity(0.04))
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 4)
                        .stroke(Color.primary.opacity(isHovered ? 0.2 : 0.08), lineWidth: 0.5)
                )
                .help(tooltip) // Ensure tooltip triggers on image in plain button style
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
