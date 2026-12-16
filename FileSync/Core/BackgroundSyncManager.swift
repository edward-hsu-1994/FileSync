//
//  BackgroundSyncManager.swift
//  FileSync
//
//  Created by Antigravity on 2026/6/19.
//

import Foundation
import SwiftData
import AppKit

private nonisolated struct WatcherSourceConfig: Sendable, Equatable {
    let path: String
    let bookmark: Data?
}

private nonisolated struct TaskScheduleSnapshot: Sendable, Equatable {
    let id: UUID
    let isEnabled: Bool
    let triggerType: SyncTriggerType
    let triggerDevicePath: String?
    let triggerInterval: Int?
    let sourcePath: String
    let sourceBookmark: Data?
    let destinationPath: String
    let destinationBookmark: Data?

    init(
        id: UUID,
        isEnabled: Bool,
        triggerType: SyncTriggerType,
        triggerDevicePath: String?,
        triggerInterval: Int?,
        sourcePath: String,
        sourceBookmark: Data?,
        destinationPath: String,
        destinationBookmark: Data?
    ) {
        self.id = id
        self.isEnabled = isEnabled
        self.triggerType = triggerType
        self.triggerDevicePath = triggerDevicePath
        self.triggerInterval = triggerInterval
        self.sourcePath = sourcePath
        self.sourceBookmark = sourceBookmark
        self.destinationPath = destinationPath
        self.destinationBookmark = destinationBookmark
    }

    init(task: SyncTaskDataModel) {
        self.init(
            id: task.id,
            isEnabled: task.isEnabled,
            triggerType: task.triggerType,
            triggerDevicePath: task.triggerDevicePath,
            triggerInterval: task.triggerInterval,
            sourcePath: task.sourcePath,
            sourceBookmark: task.sourceBookmark,
            destinationPath: task.destinationPath,
            destinationBookmark: task.destinationBookmark
        )
    }

    func withSourceBookmark(_ bookmark: Data) -> TaskScheduleSnapshot {
        TaskScheduleSnapshot(
            id: id,
            isEnabled: isEnabled,
            triggerType: triggerType,
            triggerDevicePath: triggerDevicePath,
            triggerInterval: triggerInterval,
            sourcePath: sourcePath,
            sourceBookmark: bookmark,
            destinationPath: destinationPath,
            destinationBookmark: destinationBookmark
        )
    }
}

private nonisolated struct DetachedReconcileResult: Sendable {
    let snapshots: [TaskScheduleSnapshot]
    let readyDeviceTaskIds: Set<UUID>
    let resolvedWatchers: [UUID: SecurityScopedBookmarkResolver.ResolvedAccess]
}

/// BackgroundSyncManager orchestrates automatic triggers for SyncTasks.
/// It coordinates periodic timers, real-time file system watchers (FSEvents), and external volume mount detections.
@MainActor
final class BackgroundSyncManager {
    static let shared = BackgroundSyncManager()

    private let settleDelay: Duration
    private let realtimeThrottleInterval: Duration
    private let saveCoalesceDelay: Duration
    private let bookmarkResolver: @Sendable (String, Data?) -> SecurityScopedBookmarkResolver.ResolvedAccess
    private let accessibilityChecker: @Sendable (String, Data?) -> Bool

    private struct PendingMountTrigger {
        let mountedURL: URL?
        let previouslyWatchedIds: Set<UUID>
    }

    private var modelContainer: ModelContainer?
    private weak var syncCoordinator: SyncCoordinator?
    private weak var volumeMonitor: VolumeMonitor?
    private var saveObserver: (any NSObjectProtocol)?
    private var saveCoalesceTask: Task<Void, Never>?
    private var mountTasks: [UUID: Task<Void, Never>] = [:]
    private var pendingMountTriggers: [PendingMountTrigger] = []
    private var isStarted = false
    private var reconcileGeneration: UInt64 = 0

    // Monitors, timers, and cached snapshots indexed by Task ID
    private var fileWatchers: [UUID: FileWatcher] = [:]
    private var watcherSourceConfigs: [UUID: WatcherSourceConfig] = [:]
    private var intervalTimers: [UUID: (intervalMinutes: Int, timer: Timer)] = [:]
    private var lastScheduleSnapshots: [UUID: TaskScheduleSnapshot] = [:]

    // Throttling, trailing coalescing, and mid-sync resync state indexed by Task ID
    private var lastTriggeredTimes: [UUID: ContinuousClock.Instant] = [:]
    private var trailingSyncTasks: [UUID: Task<Void, Never>] = [:]
    private var needsResyncTaskIds: Set<UUID> = []

    internal init(
        settleDelay: Duration = .seconds(1.5),
        realtimeThrottleInterval: Duration = .seconds(5),
        saveCoalesceDelay: Duration = .milliseconds(30),
        accessibilityChecker: @escaping @Sendable (String, Data?) -> Bool = TaskValidation.isDirectoryAccessible,
        bookmarkResolver: @escaping @Sendable (String, Data?) -> SecurityScopedBookmarkResolver.ResolvedAccess = SecurityScopedBookmarkResolver.resolveAndStartAccess
    ) {
        self.settleDelay = settleDelay
        self.realtimeThrottleInterval = realtimeThrottleInterval
        self.saveCoalesceDelay = saveCoalesceDelay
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

        syncCoordinator.onRunFinished = { [weak self] taskId, status, wasCancelling in
            self?.handleSyncFinished(taskId: taskId, status: status, wasCancelling: wasCancelling)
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
                self?.scheduleCoalescedReconcile()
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
        reconcileGeneration &+= 1

        saveCoalesceTask?.cancel()
        saveCoalesceTask = nil

        for (_, task) in mountTasks {
            task.cancel()
        }
        mountTasks.removeAll()
        pendingMountTriggers.removeAll()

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
        lastScheduleSnapshots.removeAll()

        lastTriggeredTimes.removeAll()
    }

    /// Handles mount/unmount events from `VolumeMonitor` (or direct test calls).
    internal func handleVolumeEvent(_ event: VolumeChangeEvent) {
        switch event {
        case .mounted(let mountedURL):
            let previouslyWatchedIds = Set(fileWatchers.keys)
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

                let mainContext = modelContainer.mainContext
                let descriptor = FetchDescriptor<SyncTaskDataModel>()
                guard let tasks = try? mainContext.fetch(descriptor) else { return }

                let snapshots = tasks.map(TaskScheduleSnapshot.init)
                let snapshotsById = Dictionary(uniqueKeysWithValues: snapshots.map { ($0.id, $0) })

                self.pendingMountTriggers.append(
                    PendingMountTrigger(
                        mountedURL: mountedURL,
                        previouslyWatchedIds: previouslyWatchedIds
                    )
                )

                self.reconcileGeneration &+= 1
                let generation = self.reconcileGeneration
                let cachedWatcherConfigs = self.watcherSourceConfigs
                let activeWatcherIds = Set(self.fileWatchers.keys)
                let accessibilityChecker = self.accessibilityChecker
                let bookmarkResolver = self.bookmarkResolver

                let detachedTask = Task.detached {
                    Self.computeDetachedReconcile(
                        snapshots: snapshots,
                        cachedWatcherConfigs: cachedWatcherConfigs,
                        activeWatcherIds: activeWatcherIds,
                        accessibilityChecker: accessibilityChecker,
                        bookmarkResolver: bookmarkResolver
                    )
                }
                guard let result = await detachedTask.value else { return }

                guard !Task.isCancelled,
                      self.isStarted,
                      generation == self.reconcileGeneration else {
                    Self.stopAllAccesses(result)
                    return
                }

                self.applyDetachedReconcileResult(result, snapshotsById: snapshotsById)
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
        isDeviceTaskReady(
            triggerDevicePath: task.triggerDevicePath,
            sourcePath: task.sourcePath,
            sourceBookmark: task.sourceBookmark,
            destinationPath: task.destinationPath,
            destinationBookmark: task.destinationBookmark,
            accessibilityChecker: accessibilityChecker
        )
    }

    private nonisolated static func isDeviceTaskReady(
        triggerDevicePath: String?,
        sourcePath: String,
        sourceBookmark: Data?,
        destinationPath: String,
        destinationBookmark: Data?,
        accessibilityChecker: @Sendable (String, Data?) -> Bool
    ) -> Bool {
        guard let devicePath = triggerDevicePath,
              !devicePath.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            return false
        }

        guard TaskValidation.isDevicePathValid(
            triggerDevicePath: devicePath,
            sourcePath: sourcePath,
            destinationPath: destinationPath
        ) else {
            return false
        }

        guard accessibilityChecker(devicePath, nil),
              accessibilityChecker(sourcePath, sourceBookmark),
              accessibilityChecker(destinationPath, destinationBookmark) else {
            return false
        }

        return true
    }

    /// Scans the database and reconciles currently active FSEvent monitors and timers.
    func refreshTasks() {
        guard let modelContainer else { return }
        reconcileGeneration &+= 1

        let context = modelContainer.mainContext
        let descriptor = FetchDescriptor<SyncTaskDataModel>()
        guard let tasks = try? context.fetch(descriptor) else { return }

        let snapshots = tasks.map(TaskScheduleSnapshot.init)
        lastScheduleSnapshots = Dictionary(uniqueKeysWithValues: snapshots.map { ($0.id, $0) })

        var activeWatcherIds = Set<UUID>()
        var activeTimerIds = Set<UUID>()
        var readyDeviceTaskIds = Set<UUID>()

        for (task, snapshot) in zip(tasks, snapshots) {
            guard snapshot.isEnabled else { continue }

            // 1. Process Timers (Interval Trigger)
            if snapshot.triggerType == .interval, let interval = snapshot.triggerInterval, interval > 0 {
                activeTimerIds.insert(snapshot.id)
                setupTimer(for: snapshot.id, intervalMinutes: interval)
            }

            // 2. Process File System Watchers
            let isRealtime = snapshot.triggerType == .realtime
            let isDeviceReady = snapshot.triggerType == .device
                && Self.isDeviceTaskReady(task, accessibilityChecker: accessibilityChecker)

            if isDeviceReady {
                readyDeviceTaskIds.insert(snapshot.id)
            }

            if isRealtime || isDeviceReady {
                activeWatcherIds.insert(snapshot.id)
                setupWatcher(for: snapshot)
            }
        }

        cleanupObsoleteTimers(retaining: activeTimerIds)
        cleanupObsoleteWatchers(retaining: activeWatcherIds)
        consumePendingMountTriggers(snapshots: snapshots, readyDeviceTaskIds: readyDeviceTaskIds)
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

    private func scheduleCoalescedReconcile() {
        guard isStarted else { return }
        saveCoalesceTask?.cancel()
        let delay = saveCoalesceDelay
        saveCoalesceTask = Task { @MainActor [weak self] in
            if delay > .zero {
                try? await Task.sleep(for: delay, clock: .continuous)
            }
            guard !Task.isCancelled, let self, self.isStarted else { return }
            self.saveCoalesceTask = nil
            await self.reconcileFromStoreOffMainThread()
        }
    }

    private func reconcileFromStoreOffMainThread() async {
        guard isStarted, let modelContainer else { return }
        let mainContext = modelContainer.mainContext
        let descriptor = FetchDescriptor<SyncTaskDataModel>()
        guard let tasks = try? mainContext.fetch(descriptor) else { return }

        let snapshots = tasks.map(TaskScheduleSnapshot.init)
        let snapshotsById = Dictionary(uniqueKeysWithValues: snapshots.map { ($0.id, $0) })
        if snapshotsById == lastScheduleSnapshots {
            return
        }

        reconcileGeneration &+= 1
        let generation = reconcileGeneration
        let cachedWatcherConfigs = watcherSourceConfigs
        let activeWatcherIds = Set(fileWatchers.keys)
        let accessibilityChecker = self.accessibilityChecker
        let bookmarkResolver = self.bookmarkResolver

        let detachedTask = Task.detached {
            Self.computeDetachedReconcile(
                snapshots: snapshots,
                cachedWatcherConfigs: cachedWatcherConfigs,
                activeWatcherIds: activeWatcherIds,
                accessibilityChecker: accessibilityChecker,
                bookmarkResolver: bookmarkResolver
            )
        }
        let result = await detachedTask.value

        guard !Task.isCancelled,
              isStarted,
              generation == reconcileGeneration else {
            Self.stopAllAccesses(result)
            return
        }

        applyDetachedReconcileResult(result, snapshotsById: snapshotsById)
    }

    private nonisolated static func computeDetachedReconcile(
        snapshots: [TaskScheduleSnapshot],
        cachedWatcherConfigs: [UUID: WatcherSourceConfig],
        activeWatcherIds: Set<UUID>,
        accessibilityChecker: @Sendable (String, Data?) -> Bool,
        bookmarkResolver: @Sendable (String, Data?) -> SecurityScopedBookmarkResolver.ResolvedAccess
    ) -> DetachedReconcileResult? {
        var readyDeviceTaskIds = Set<UUID>()
        var resolvedWatchers: [UUID: SecurityScopedBookmarkResolver.ResolvedAccess] = [:]

        for snapshot in snapshots where snapshot.isEnabled {
            if Task.isCancelled {
                for access in resolvedWatchers.values {
                    SecurityScopedBookmarkResolver.stopAccess(access)
                }
                return nil
            }

            let isRealtime = snapshot.triggerType == .realtime
            let isDeviceReady = snapshot.triggerType == .device && isDeviceTaskReady(
                triggerDevicePath: snapshot.triggerDevicePath,
                sourcePath: snapshot.sourcePath,
                sourceBookmark: snapshot.sourceBookmark,
                destinationPath: snapshot.destinationPath,
                destinationBookmark: snapshot.destinationBookmark,
                accessibilityChecker: accessibilityChecker
            )

            if isDeviceReady {
                readyDeviceTaskIds.insert(snapshot.id)
            }

            if isRealtime || isDeviceReady {
                if activeWatcherIds.contains(snapshot.id),
                   let cached = cachedWatcherConfigs[snapshot.id],
                   cached.path == snapshot.sourcePath,
                   cached.bookmark == snapshot.sourceBookmark {
                    continue
                }
                resolvedWatchers[snapshot.id] = bookmarkResolver(snapshot.sourcePath, snapshot.sourceBookmark)
            }
        }

        if Task.isCancelled {
            for access in resolvedWatchers.values {
                SecurityScopedBookmarkResolver.stopAccess(access)
            }
            return nil
        }

        return DetachedReconcileResult(
            snapshots: snapshots,
            readyDeviceTaskIds: readyDeviceTaskIds,
            resolvedWatchers: resolvedWatchers
        )
    }

    private nonisolated static func stopAllAccesses(_ result: DetachedReconcileResult?) {
        guard let result else { return }
        for access in result.resolvedWatchers.values {
            SecurityScopedBookmarkResolver.stopAccess(access)
        }
    }

    private func applyDetachedReconcileResult(
        _ result: DetachedReconcileResult?,
        snapshotsById: [UUID: TaskScheduleSnapshot]
    ) {
        guard let result else { return }

        var remainingAccesses = result.resolvedWatchers
        defer {
            for access in remainingAccesses.values {
                SecurityScopedBookmarkResolver.stopAccess(access)
            }
        }

        lastScheduleSnapshots = snapshotsById

        var activeWatcherIds = Set<UUID>()
        var activeTimerIds = Set<UUID>()

        for snapshot in result.snapshots where snapshot.isEnabled {
            if snapshot.triggerType == .interval, let interval = snapshot.triggerInterval, interval > 0 {
                activeTimerIds.insert(snapshot.id)
                setupTimer(for: snapshot.id, intervalMinutes: interval)
            }

            let isRealtime = snapshot.triggerType == .realtime
            let isDeviceReady = result.readyDeviceTaskIds.contains(snapshot.id)
            if isRealtime || isDeviceReady {
                activeWatcherIds.insert(snapshot.id)
                if let access = remainingAccesses.removeValue(forKey: snapshot.id) {
                    applyResolvedWatcherAccess(access, for: snapshot)
                }
            }
        }

        cleanupObsoleteTimers(retaining: activeTimerIds)
        cleanupObsoleteWatchers(retaining: activeWatcherIds)
        consumePendingMountTriggers(snapshots: result.snapshots, readyDeviceTaskIds: result.readyDeviceTaskIds)
    }

    private func consumePendingMountTriggers(
        snapshots: [TaskScheduleSnapshot],
        readyDeviceTaskIds: Set<UUID>
    ) {
        guard isStarted, !pendingMountTriggers.isEmpty else { return }

        let triggers = pendingMountTriggers
        pendingMountTriggers.removeAll()

        var triggeredTaskIds = Set<UUID>()
        for trigger in triggers {
            let mountedPath = trigger.mountedURL?.standardizedFileURL.path
            for snapshot in snapshots where snapshot.isEnabled && snapshot.triggerType == .device {
                guard readyDeviceTaskIds.contains(snapshot.id),
                      !triggeredTaskIds.contains(snapshot.id) else {
                    continue
                }

                let matchesMountedVolume: Bool
                if let mountedPath, let devicePath = snapshot.triggerDevicePath {
                    let normalizedDevicePath = URL(fileURLWithPath: devicePath).standardizedFileURL.path
                    matchesMountedVolume = normalizedDevicePath == mountedPath
                        || TaskValidation.isPath(normalizedDevicePath, insideVolume: mountedPath)
                } else {
                    matchesMountedVolume = false
                }

                let becameNewlyAccessible = !trigger.previouslyWatchedIds.contains(snapshot.id)
                if matchesMountedVolume || becameNewlyAccessible {
                    triggeredTaskIds.insert(snapshot.id)
                    triggerSync(taskId: snapshot.id)
                }
            }
        }
    }

    private func cleanupObsoleteTimers(retaining activeTimerIds: Set<UUID>) {
        for taskId in intervalTimers.keys where !activeTimerIds.contains(taskId) {
            intervalTimers[taskId]?.timer.invalidate()
            intervalTimers.removeValue(forKey: taskId)
        }
    }

    private func cleanupObsoleteWatchers(retaining activeWatcherIds: Set<UUID>) {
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

    private func setupTimer(for taskId: UUID, intervalMinutes: Int) {
        if let existing = intervalTimers[taskId] {
            if existing.intervalMinutes == intervalMinutes {
                return
            }
            existing.timer.invalidate()
        }

        let intervalSeconds = TimeInterval(intervalMinutes * 60)
        let timer = Timer.scheduledTimer(withTimeInterval: intervalSeconds, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.triggerSync(taskId: taskId)
            }
        }
        intervalTimers[taskId] = (intervalMinutes: intervalMinutes, timer: timer)
    }

    private func setupWatcher(for snapshot: TaskScheduleSnapshot) {
        if fileWatchers[snapshot.id] != nil,
           let cached = watcherSourceConfigs[snapshot.id],
           cached.path == snapshot.sourcePath,
           cached.bookmark == snapshot.sourceBookmark {
            return
        }

        let access = bookmarkResolver(snapshot.sourcePath, snapshot.sourceBookmark)
        applyResolvedWatcherAccess(access, for: snapshot)
    }

    private func applyResolvedWatcherAccess(
        _ access: SecurityScopedBookmarkResolver.ResolvedAccess,
        for snapshot: TaskScheduleSnapshot
    ) {
        let watchPath = access.url.path
        let effectiveBookmark = access.refreshedBookmark ?? snapshot.sourceBookmark

        if let existingWatcher = fileWatchers[snapshot.id],
           existingWatcher.watchedPath == watchPath,
           existingWatcher.configuredSourcePath == snapshot.sourcePath {
            SecurityScopedBookmarkResolver.stopAccess(access)
            watcherSourceConfigs[snapshot.id] = WatcherSourceConfig(
                path: snapshot.sourcePath,
                bookmark: effectiveBookmark
            )
        } else {
            if let existingWatcher = fileWatchers[snapshot.id] {
                existingWatcher.stop()
                fileWatchers.removeValue(forKey: snapshot.id)
            }

            let taskId = snapshot.id
            let watcher = FileWatcher(
                access: access,
                configuredSourcePath: snapshot.sourcePath
            ) { [weak self] in
                Task { @MainActor [weak self] in
                    self?.triggerSyncWithThrottling(taskId: taskId)
                }
            }

            watcher.start()
            fileWatchers[snapshot.id] = watcher
            watcherSourceConfigs[snapshot.id] = WatcherSourceConfig(
                path: snapshot.sourcePath,
                bookmark: effectiveBookmark
            )
        }

        if let refreshed = access.refreshedBookmark,
           refreshed != snapshot.sourceBookmark,
           let modelContainer {
            let taskId = snapshot.id
            lastScheduleSnapshots[taskId] = (lastScheduleSnapshots[taskId] ?? snapshot).withSourceBookmark(refreshed)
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
                        guard !Task.isCancelled, let self else { return }
                        self.trailingSyncTasks.removeValue(forKey: taskId)
                        guard self.isStarted, self.fileWatchers[taskId] != nil else {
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

    private func handleSyncFinished(taskId: UUID, status: SyncRunStatus, wasCancelling: Bool) {
        trailingSyncTasks.removeValue(forKey: taskId)?.cancel()

        guard needsResyncTaskIds.remove(taskId) != nil else { return }
        guard status == .success, !wasCancelling else { return }
        guard isStarted, fileWatchers[taskId] != nil else { return }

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
