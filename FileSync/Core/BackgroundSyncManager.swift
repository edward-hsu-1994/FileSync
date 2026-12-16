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

    private let settleDelay: Duration
    private let realtimeThrottleInterval: Duration
    private let bookmarkResolver: @Sendable (String, Data?) -> SecurityScopedBookmarkResolver.ResolvedAccess
    private let accessibilityChecker: @Sendable (String, Data?) -> Bool

    private var modelContainer: ModelContainer?
    private weak var syncCoordinator: SyncCoordinator?
    private weak var volumeMonitor: VolumeMonitor?
    private var saveObserver: (any NSObjectProtocol)?
    private var mountTasks: [UUID: Task<Void, Never>] = [:]
    private var isStarted = false

    // Monitors and timers indexed by Task ID
    private var fileWatchers: [UUID: FileWatcher] = [:]
    private var watcherSourceConfigs: [UUID: (path: String, bookmark: Data?)] = [:]
    private var intervalTimers: [UUID: (intervalMinutes: Int, timer: Timer)] = [:]

    // Throttling, trailing coalescing, and mid-sync resync state indexed by Task ID
    private var lastTriggeredTimes: [UUID: ContinuousClock.Instant] = [:]
    private var trailingSyncTasks: [UUID: Task<Void, Never>] = [:]
    private var needsResyncTaskIds: Set<UUID> = []

    internal init(
        settleDelay: Duration = .seconds(1.5),
        realtimeThrottleInterval: Duration = .seconds(5),
        accessibilityChecker: @escaping @Sendable (String, Data?) -> Bool = TaskValidation.isDirectoryAccessible,
        bookmarkResolver: @escaping @Sendable (String, Data?) -> SecurityScopedBookmarkResolver.ResolvedAccess = SecurityScopedBookmarkResolver.resolveAndStartAccess
    ) {
        self.settleDelay = settleDelay
        self.realtimeThrottleInterval = realtimeThrottleInterval
        self.accessibilityChecker = accessibilityChecker
        self.bookmarkResolver = bookmarkResolver
    }

    isolated deinit {
        stop()
    }

    /// Starts the background sync engine.
    func start(modelContainer: ModelContainer, syncCoordinator: SyncCoordinator, volumeMonitor: VolumeMonitor) {
        stop()

        self.modelContainer = modelContainer
        self.syncCoordinator = syncCoordinator
        self.volumeMonitor = volumeMonitor
        self.isStarted = true

        syncCoordinator.onRunFinished = { [weak self] taskId, status in
            self?.handleSyncFinished(taskId: taskId, status: status)
        }

        // Initial setup
        refreshTasks()

        // Watch for SwiftData store updates to update scheduling
        saveObserver = NotificationCenter.default.addObserver(
            forName: ModelContext.didSave,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.refreshTasks()
            }
        }

        // Listen to volume mount / unmount events via VolumeMonitor
        volumeMonitor.onVolumeEvent = { [weak self] event in
            self?.handleVolumeEvent(event)
        }
    }

    /// Stops all timers, file watchers, and observers.
    func stop() {
        isStarted = false

        for (_, task) in mountTasks {
            task.cancel()
        }
        mountTasks.removeAll()

        for (_, task) in trailingSyncTasks {
            task.cancel()
        }
        trailingSyncTasks.removeAll()
        needsResyncTaskIds.removeAll()

        if let saveObserver {
            NotificationCenter.default.removeObserver(saveObserver)
            self.saveObserver = nil
        }

        volumeMonitor?.onVolumeEvent = nil
        volumeMonitor = nil
        syncCoordinator?.onRunFinished = nil
        syncCoordinator = nil
        modelContainer = nil

        for (_, entry) in intervalTimers {
            entry.timer.invalidate()
        }
        intervalTimers.removeAll()

        for (_, watcher) in fileWatchers {
            watcher.stop()
        }
        fileWatchers.removeAll()
        watcherSourceConfigs.removeAll()

        lastTriggeredTimes.removeAll()
    }

    /// Handles mount/unmount events from `VolumeMonitor` (or direct test calls).
    internal func handleVolumeEvent(_ event: VolumeChangeEvent) {
        switch event {
        case .mounted(let mountedURL):
            let mountTaskId = UUID()
            let delay = settleDelay
            let task = Task { @MainActor [weak self] in
                defer {
                    self?.mountTasks.removeValue(forKey: mountTaskId)
                }

                if delay > .zero {
                    try? await Task.sleep(for: delay)
                }
                guard !Task.isCancelled, let self, self.isStarted, let modelContainer = self.modelContainer else {
                    return
                }

                let previouslyWatchedIds = Set(self.fileWatchers.keys)
                self.refreshTasks()

                let context = ModelContext(modelContainer)
                let descriptor = FetchDescriptor<SyncTaskDataModel>()
                guard let tasks = try? context.fetch(descriptor) else { return }

                let mountedPath = mountedURL?.standardizedFileURL.path
                for task in tasks where task.isEnabled && task.triggerType == .device {
                    guard Self.isDeviceTaskReady(task, accessibilityChecker: self.accessibilityChecker) else {
                        continue
                    }

                    let matchesMountedVolume: Bool
                    if let mountedPath, let devicePath = task.triggerDevicePath {
                        let normalizedDevicePath = URL(fileURLWithPath: devicePath).standardizedFileURL.path
                        matchesMountedVolume = normalizedDevicePath == mountedPath
                            || TaskValidation.isPath(normalizedDevicePath, insideVolume: mountedPath)
                    } else {
                        matchesMountedVolume = false
                    }

                    let becameNewlyAccessible = !previouslyWatchedIds.contains(task.id)
                    if matchesMountedVolume || becameNewlyAccessible {
                        self.triggerSync(taskId: task.id)
                    }
                }
            }
            mountTasks[mountTaskId] = task

        case .unmounted:
            refreshTasks()
        }
    }

    /// Validates whether a `.device` task has a valid `triggerDevicePath` and accessible device, source, and destination directories.
    static func isDeviceTaskReady(
        _ task: SyncTaskDataModel,
        accessibilityChecker: @Sendable (String, Data?) -> Bool = TaskValidation.isDirectoryAccessible
    ) -> Bool {
        guard let devicePath = task.triggerDevicePath,
              !devicePath.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            return false
        }

        guard TaskValidation.isDevicePathValid(
            triggerDevicePath: devicePath,
            sourcePath: task.sourcePath,
            destinationPath: task.destinationPath
        ) else {
            return false
        }

        guard accessibilityChecker(devicePath, nil),
              accessibilityChecker(task.sourcePath, task.sourceBookmark),
              accessibilityChecker(task.destinationPath, task.destinationBookmark) else {
            return false
        }

        return true
    }

    /// Scans the database and reconciles currently active FSEvent monitors and timers.
    func refreshTasks() {
        guard let modelContainer else { return }
        let context = ModelContext(modelContainer)

        let descriptor = FetchDescriptor<SyncTaskDataModel>()
        guard let tasks = try? context.fetch(descriptor) else { return }

        var activeWatcherIds = Set<UUID>()
        var activeTimerIds = Set<UUID>()

        for task in tasks {
            guard task.isEnabled else { continue }

            // 1. Process Timers (Interval Trigger)
            if task.triggerType == .interval, let interval = task.triggerInterval, interval > 0 {
                activeTimerIds.insert(task.id)
                setupTimer(for: task, intervalMinutes: interval)
            }

            // 2. Process File System Watchers
            let isRealtime = task.triggerType == .realtime
            let isDeviceReady = task.triggerType == .device
                && Self.isDeviceTaskReady(task, accessibilityChecker: accessibilityChecker)

            if isRealtime || isDeviceReady {
                activeWatcherIds.insert(task.id)
                setupWatcher(for: task)
            }
        }

        // Clean up obsolete timers
        for taskId in intervalTimers.keys where !activeTimerIds.contains(taskId) {
            intervalTimers[taskId]?.timer.invalidate()
            intervalTimers.removeValue(forKey: taskId)
        }

        // Clean up obsolete watchers
        for taskId in fileWatchers.keys where !activeWatcherIds.contains(taskId) {
            fileWatchers[taskId]?.stop()
            fileWatchers.removeValue(forKey: taskId)
            watcherSourceConfigs.removeValue(forKey: taskId)
            trailingSyncTasks[taskId]?.cancel()
            trailingSyncTasks.removeValue(forKey: taskId)
            needsResyncTaskIds.remove(taskId)
            lastTriggeredTimes.removeValue(forKey: taskId)
        }
    }

    // MARK: - Internal Test Seams

    internal func activeTimerIdentity(for taskId: UUID) -> ObjectIdentifier? {
        intervalTimers[taskId].map { ObjectIdentifier($0.timer) }
    }

    internal func activeWatcherIdentity(for taskId: UUID) -> ObjectIdentifier? {
        fileWatchers[taskId].map { ObjectIdentifier($0) }
    }

    internal func activeWatcherPath(for taskId: UUID) -> String? {
        fileWatchers[taskId]?.watchedPath
    }

    internal func simulateFileChange(for taskId: UUID) {
        triggerSyncWithThrottling(taskId: taskId)
    }

    // MARK: - Private Helpers

    private func setupTimer(for task: SyncTaskDataModel, intervalMinutes: Int) {
        if let existing = intervalTimers[task.id] {
            if existing.intervalMinutes == intervalMinutes {
                return
            }
            existing.timer.invalidate()
        }

        let intervalSeconds = TimeInterval(intervalMinutes * 60)
        let taskId = task.id
        let timer = Timer.scheduledTimer(withTimeInterval: intervalSeconds, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.triggerSync(taskId: taskId)
            }
        }
        intervalTimers[task.id] = (intervalMinutes: intervalMinutes, timer: timer)
    }

    private func setupWatcher(for task: SyncTaskDataModel) {
        if fileWatchers[task.id] != nil,
           let cached = watcherSourceConfigs[task.id],
           cached.path == task.sourcePath,
           cached.bookmark == task.sourceBookmark {
            return
        }

        let access = bookmarkResolver(task.sourcePath, task.sourceBookmark)
        let watchPath = access.url.path
        let effectiveBookmark = access.refreshedBookmark ?? task.sourceBookmark

        if let existingWatcher = fileWatchers[task.id],
           existingWatcher.watchedPath == watchPath,
           existingWatcher.configuredSourcePath == task.sourcePath {
            SecurityScopedBookmarkResolver.stopAccess(access)
            watcherSourceConfigs[task.id] = (path: task.sourcePath, bookmark: effectiveBookmark)
        } else {
            if let existingWatcher = fileWatchers[task.id] {
                existingWatcher.stop()
                fileWatchers.removeValue(forKey: task.id)
            }

            let taskId = task.id
            let watcher = FileWatcher(
                access: access,
                configuredSourcePath: task.sourcePath
            ) { [weak self] in
                Task { @MainActor [weak self] in
                    self?.triggerSyncWithThrottling(taskId: taskId)
                }
            }

            watcher.start()
            fileWatchers[task.id] = watcher
            watcherSourceConfigs[task.id] = (path: task.sourcePath, bookmark: effectiveBookmark)
        }

        if let refreshed = access.refreshedBookmark,
           refreshed != task.sourceBookmark,
           let modelContainer {
            let taskId = task.id
            let mainContext = modelContainer.mainContext
            let descriptor = FetchDescriptor<SyncTaskDataModel>(
                predicate: #Predicate<SyncTaskDataModel> { $0.id == taskId }
            )
            if let modelTask = try? mainContext.fetch(descriptor).first {
                modelTask.sourceBookmark = refreshed
                try? mainContext.save()
            }
        }
    }

    private func triggerSync(taskId: UUID) {
        syncCoordinator?.startSync(taskId: taskId)
    }

    private func triggerSyncWithThrottling(taskId: UUID) {
        guard isStarted, fileWatchers[taskId] != nil else { return }

        if syncCoordinator?.isSyncing(taskId: taskId) == true {
            needsResyncTaskIds.insert(taskId)
            return
        }

        let now = ContinuousClock.now
        if let lastTrigger = lastTriggeredTimes[taskId] {
            let elapsed = now - lastTrigger
            if elapsed < realtimeThrottleInterval {
                if trailingSyncTasks[taskId] == nil {
                    let remaining = realtimeThrottleInterval - elapsed
                    trailingSyncTasks[taskId] = Task { @MainActor [weak self] in
                        try? await Task.sleep(for: remaining, clock: .continuous)
                        guard let self else { return }
                        self.trailingSyncTasks.removeValue(forKey: taskId)
                        guard !Task.isCancelled, self.isStarted, self.fileWatchers[taskId] != nil else {
                            return
                        }
                        self.triggerSyncWithThrottling(taskId: taskId)
                    }
                }
                return
            }
        }

        trailingSyncTasks[taskId]?.cancel()
        trailingSyncTasks.removeValue(forKey: taskId)
        lastTriggeredTimes[taskId] = now
        triggerSync(taskId: taskId)
    }

    private func handleSyncFinished(taskId: UUID, status: SyncRunStatus) {
        guard needsResyncTaskIds.remove(taskId) != nil else { return }
        guard status != .stopped else { return }
        guard isStarted, fileWatchers[taskId] != nil else { return }

        trailingSyncTasks[taskId]?.cancel()
        trailingSyncTasks.removeValue(forKey: taskId)
        lastTriggeredTimes[taskId] = ContinuousClock.now
        triggerSync(taskId: taskId)
    }
}

// MARK: - FileWatcher implementation using FSEvents

private nonisolated final class FileWatcher {
    private var streamRef: FSEventStreamRef?
    private let access: SecurityScopedBookmarkResolver.ResolvedAccess
    private var didStopAccess = false
    let watchedPath: String
    let configuredSourcePath: String
    private let callback: @Sendable () -> Void
    private let dispatchQueue = DispatchQueue(label: "com.edwardhsu.filesync.filewatcher")

    init(
        access: SecurityScopedBookmarkResolver.ResolvedAccess,
        configuredSourcePath: String,
        callback: @escaping @Sendable () -> Void
    ) {
        self.access = access
        self.watchedPath = access.url.path
        self.configuredSourcePath = configuredSourcePath
        self.callback = callback
    }

    func start() {
        guard streamRef == nil, !watchedPath.isEmpty else { return }

        let retainedInfo = Unmanaged.passRetained(self).toOpaque()
        var context = FSEventStreamContext(
            version: 0,
            info: retainedInfo,
            retain: nil,
            release: { info in
                guard let info else { return }
                Unmanaged<FileWatcher>.fromOpaque(info).release()
            },
            copyDescription: nil
        )

        let pathsToWatch = [watchedPath] as CFArray
        let latency: TimeInterval = 2.0

        let callbackFunction: FSEventStreamCallback = { _, clientCallBackInfo, _, _, _, _ in
            guard let clientCallBackInfo else { return }
            let watcher = Unmanaged<FileWatcher>.fromOpaque(clientCallBackInfo).takeUnretainedValue()
            watcher.callback()
        }

        guard let stream = FSEventStreamCreate(
            kCFAllocatorDefault,
            callbackFunction,
            &context,
            pathsToWatch,
            FSEventStreamEventId(kFSEventStreamEventIdSinceNow),
            latency,
            FSEventStreamCreateFlags(kFSEventStreamCreateFlagFileEvents | kFSEventStreamCreateFlagUseCFTypes)
        ) else {
            Unmanaged<FileWatcher>.fromOpaque(retainedInfo).release()
            return
        }

        streamRef = stream
        FSEventStreamSetDispatchQueue(stream, dispatchQueue)
        FSEventStreamStart(stream)
    }

    func stop() {
        if let stream = streamRef {
            FSEventStreamStop(stream)
            FSEventStreamInvalidate(stream)
            FSEventStreamRelease(stream)
            streamRef = nil
        }

        if !didStopAccess {
            SecurityScopedBookmarkResolver.stopAccess(access)
            didStopAccess = true
        }
    }

    deinit {
        stop()
    }
}
