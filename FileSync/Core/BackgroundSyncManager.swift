//
//  BackgroundSyncManager.swift
//  FileSync
//
//  Created by Antigravity on 2026/6/19.
//

import Foundation
import SwiftData
import AppKit

/// BackgroundSyncManager orchestrates automatic triggers for SyncTasks.
/// It coordinates periodic timers, real-time file system watchers (FSEvents), and external volume mount detections.
@MainActor
final class BackgroundSyncManager {
    static let shared = BackgroundSyncManager()
    
    private var modelContainer: ModelContainer?
    private var modelContext: ModelContext?
    
    // Monitors and timers indexed by Task ID
    private var fileWatchers: [UUID: FileWatcher] = [:]
    private var intervalTimers: [UUID: Timer] = [:]
    
    // Set to prevent rapid successive triggers of the same task
    private var lastTriggeredTimes: [UUID: Date] = [:]
    
    private init() {}
    
    /// Starts the background sync engine.
    /// - Parameter modelContainer: The SwiftData container to resolve contexts.
    func start(modelContainer: ModelContainer) {
        self.modelContainer = modelContainer
        self.modelContext = ModelContext(modelContainer)
        
        // Initial setup
        refreshTasks()
        
        // Watch for SwiftData store updates to update scheduling
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(handleDatabaseSave),
            name: .NSManagedObjectContextDidSave,
            object: nil
        )
        
        // Listen to device mount / unmount events
        NSWorkspace.shared.notificationCenter.addObserver(
            self,
            selector: #selector(handleVolumeMount),
            name: NSWorkspace.didMountNotification,
            object: nil
        )
        NSWorkspace.shared.notificationCenter.addObserver(
            self,
            selector: #selector(handleVolumeUnmount),
            name: NSWorkspace.didUnmountNotification,
            object: nil
        )
    }
    
    @objc private func handleDatabaseSave(_ notification: Notification) {
        Task { @MainActor in
            self.refreshTasks()
        }
    }
    
    @objc private func handleVolumeMount(_ notification: Notification) {
        // Debounce slightly to allow the volume to fully settle
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 1_500_000_000) // 1.5 seconds
            self.refreshTasks()
        }
    }
    
    @objc private func handleVolumeUnmount(_ notification: Notification) {
        Task { @MainActor in
            self.refreshTasks()
        }
    }
    
    /// Scans the database and reconciles currently active FSEvent monitors and timers.
    func refreshTasks() {
        guard let context = modelContext else { return }
        
        let descriptor = FetchDescriptor<SyncTaskDataModel>()
        guard let tasks = try? context.fetch(descriptor) else { return }
        
        // Track task IDs that should be active
        var activeWatcherIds = Set<UUID>()
        var activeTimerIds = Set<UUID>()
        
        for task in tasks {
            guard task.isEnabled else { continue }
            
            // 1. Process Timers (Interval Trigger)
            if task.triggerType == .interval, let interval = task.triggerInterval {
                activeTimerIds.insert(task.id)
                setupTimer(for: task, intervalMinutes: interval)
            }
            
            // 2. Process File System Watchers
            // Both realtime AND device triggers (if the device is currently mounted/available) include file watching.
            let isRealtime = task.triggerType == .realtime
            let isDeviceMounted = task.triggerType == .device && isPathAccessible(task.sourcePath)
            
            if isRealtime || isDeviceMounted {
                activeWatcherIds.insert(task.id)
                setupWatcher(for: task)
            }
        }
        
        // Clean up obsolete timers
        for taskId in intervalTimers.keys where !activeTimerIds.contains(taskId) {
            intervalTimers[taskId]?.invalidate()
            intervalTimers.removeValue(forKey: taskId)
        }
        
        // Clean up obsolete watchers
        for taskId in fileWatchers.keys where !activeWatcherIds.contains(taskId) {
            fileWatchers[taskId]?.stop()
            fileWatchers.removeValue(forKey: taskId)
        }
    }
    
    private func setupTimer(for task: SyncTaskDataModel, intervalMinutes: Int) {
        // If timer already exists, check if interval changed
        if let existingTimer = intervalTimers[task.id] {
            // Swift Timers don't easily reveal their interval, so we recreate it to ensure accuracy.
            existingTimer.invalidate()
        }
        
        let intervalSeconds = TimeInterval(intervalMinutes * 60)
        let taskId = task.id
        let timer = Timer.scheduledTimer(withTimeInterval: intervalSeconds, repeats: true) { [weak self] _ in
            guard let self = self else { return }
            Task { @MainActor in
                self.triggerSync(taskId: taskId)
            }
        }
        intervalTimers[task.id] = timer
    }
    
    private func setupWatcher(for task: SyncTaskDataModel) {
        // If watcher already exists for this path, do nothing
        if let watcher = fileWatchers[task.id] {
            if watcher.path == task.sourcePath {
                return
            } else {
                // Path changed, recreate watcher
                watcher.stop()
                fileWatchers.removeValue(forKey: task.id)
            }
        }
        
        // Resolve security scoped URL from bookmark if possible
        var sourceURL: URL? = nil
        if let bookmarkData = task.sourceBookmark {
            var isStale = false
            sourceURL = try? URL(resolvingBookmarkData: bookmarkData, options: .withSecurityScope, relativeTo: nil, bookmarkDataIsStale: &isStale)
        }
        
        let targetURL = sourceURL ?? URL(fileURLWithPath: task.sourcePath)
        
        let watcher = FileWatcher(url: targetURL, path: task.sourcePath) { [weak self] in
            guard let self = self else { return }
            Task { @MainActor in
                // File changes detected, trigger sync (throttled)
                self.triggerSyncWithThrottling(taskId: task.id)
            }
        }
        
        // Trigger a normal sync once before we start monitoring to reconcile any existing changes
        triggerSync(taskId: task.id)
        
        watcher.start()
        fileWatchers[task.id] = watcher
    }
    

    
    private func triggerSync(taskId: UUID) {
        NotificationCenter.default.post(
            name: Notification.Name("TriggerSyncNotification"),
            object: taskId
        )
    }
    
    private func triggerSyncWithThrottling(taskId: UUID) {
        let now = Date()
        if let lastTrigger = lastTriggeredTimes[taskId] {
            // Debounce/Throttle file events: Don't trigger within 5 seconds of the last execution trigger
            if now.timeIntervalSince(lastTrigger) < 5.0 {
                return
            }
        }
        lastTriggeredTimes[taskId] = now
        triggerSync(taskId: taskId)
    }
    
    private func isPathAccessible(_ path: String) -> Bool {
        return FileManager.default.fileExists(atPath: path)
    }
}

extension String {
    fileprivate var standardizedPath: String {
        return URL(fileURLWithPath: self).standardized.path
    }
}

// MARK: - FileWatcher implementation using FSEvents

private class FileWatcher {
    private var streamRef: FSEventStreamRef?
    let url: URL
    let path: String
    private let callback: () -> Void
    private var isAccessing = false
    
    init(url: URL, path: String, callback: @escaping () -> Void) {
        self.url = url
        self.path = path
        self.callback = callback
    }
    
    func start() {
        // Access security scoped folder if needed (Sandbox requirement)
        isAccessing = url.startAccessingSecurityScopedResource()
        
        var context = FSEventStreamContext(
            version: 0,
            info: UnsafeMutableRawPointer(Unmanaged.passUnretained(self).toOpaque()),
            retain: nil,
            release: nil,
            copyDescription: nil
        )
        
        let pathsToWatch = [url.path] as CFArray
        let latency: TimeInterval = 2.0 // Latency in seconds to coalesce events
        
        let callbackFunction: FSEventStreamCallback = { (streamRef, clientCallBackInfo, numEvents, eventPaths, eventFlags, eventIds) in
            guard let clientCallBackInfo = clientCallBackInfo else { return }
            let watcher = Unmanaged<FileWatcher>.fromOpaque(clientCallBackInfo).takeUnretainedValue()
            watcher.callback()
        }
        
        streamRef = FSEventStreamCreate(
            kCFAllocatorDefault,
            callbackFunction,
            &context,
            pathsToWatch,
            FSEventStreamEventId(kFSEventStreamEventIdSinceNow),
            latency,
            FSEventStreamCreateFlags(kFSEventStreamCreateFlagFileEvents | kFSEventStreamCreateFlagUseCFTypes)
        )
        
        if let stream = streamRef {
            FSEventStreamSetDispatchQueue(stream, DispatchQueue.global(qos: .background))
            FSEventStreamStart(stream)
        }
    }
    
    func stop() {
        if let stream = streamRef {
            FSEventStreamStop(stream)
            FSEventStreamInvalidate(stream)
            FSEventStreamRelease(stream)
            streamRef = nil
        }
        
        if isAccessing {
            url.stopAccessingSecurityScopedResource()
            isAccessing = false
        }
    }
    
    deinit {
        stop()
    }
}
