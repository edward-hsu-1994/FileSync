//
//  BackgroundSyncManagerTests.swift
//  FileSyncTests
//

import Dispatch
import Foundation
import SwiftData
import Synchronization
import Testing
@testable import FileSync

private nonisolated final class RecordingSyncRunner: SyncProcessRunning, Sendable {
    private let recordedIds = Mutex<[UUID]>([])

    var startedTaskIds: [UUID] {
        recordedIds.withLock { $0 }
    }

    func run(request: SyncExecutionRequest, onEvent: @escaping @Sendable (SyncExecutionEvent) -> Void) async {
        recordedIds.withLock { $0.append(request.taskId) }
        onEvent(.completed)
    }

    func cancel(runToken: UUID) {}
}

private nonisolated final class ControllableSyncRunner: SyncProcessRunning, Sendable {
    private struct State {
        var startedRequests: [SyncExecutionRequest] = []
        var activeContinuations: [UUID: CheckedContinuation<Void, Never>] = [:]
        var eventHandlers: [UUID: @Sendable (SyncExecutionEvent) -> Void] = [:]
    }

    private let state = Mutex(State())

    var startedTaskIds: [UUID] {
        state.withLock { $0.startedRequests.map(\.taskId) }
    }

    var activeRunCount: Int {
        state.withLock { $0.activeContinuations.count }
    }

    func run(request: SyncExecutionRequest, onEvent: @escaping @Sendable (SyncExecutionEvent) -> Void) async {
        await withCheckedContinuation { continuation in
            state.withLock { state in
                state.startedRequests.append(request)
                state.eventHandlers[request.runToken] = onEvent
                state.activeContinuations[request.runToken] = continuation
            }
        }
    }

    func cancel(runToken: UUID) {}

    func finishLatestRun(for taskId: UUID, with events: [SyncExecutionEvent]) {
        let (handler, continuation) = state.withLock { state -> ((@Sendable (SyncExecutionEvent) -> Void)?, CheckedContinuation<Void, Never>?) in
            guard let runToken = state.startedRequests.last(where: {
                $0.taskId == taskId && state.activeContinuations[$0.runToken] != nil
            })?.runToken else {
                return (nil, nil)
            }
            let handler = state.eventHandlers.removeValue(forKey: runToken)
            let continuation = state.activeContinuations.removeValue(forKey: runToken)
            return (handler, continuation)
        }
        if let handler {
            for event in events {
                handler(event)
            }
        }
        continuation?.resume()
    }
}

private nonisolated final class MutableAccessibilityBox: Sendable {
    private let inaccessiblePaths = Mutex<Set<String>>([])

    func setInaccessible(_ paths: Set<String>) {
        inaccessiblePaths.withLock { $0 = paths }
    }

    func isAccessible(_ path: String) -> Bool {
        inaccessiblePaths.withLock { !$0.contains(path) }
    }
}

@MainActor
struct BackgroundSyncManagerTests {
    private func waitUntil(timeout: Duration = .seconds(2), condition: () -> Bool) async {
        let clock = ContinuousClock()
        let deadline = clock.now + timeout
        while !condition() && clock.now < deadline {
            try? await Task.sleep(for: .milliseconds(10))
        }
    }

    @Test
    func preservesUnchangedIntervalTimersAndRecreatesOnIntervalChange() throws {
        let container = try AppDelegate.makeModelContainer(inMemory: true)
        let runner = RecordingSyncRunner()
        let coordinator = SyncCoordinator(modelContainer: container, runner: runner)
        let monitor = VolumeMonitor(startObserving: false)
        let manager = BackgroundSyncManager(settleDelay: .zero) { _, _ in true }
        defer {
            manager.stop()
            monitor.stop()
        }

        let task = SyncTaskDataModel(
            id: UUID(),
            name: "Interval Task",
            sourcePath: "/tmp/src",
            sourceBookmark: nil,
            destinationPath: "/tmp/dst",
            destinationBookmark: nil,
            isEnabled: true,
            triggerType: .interval,
            triggerDevicePath: nil,
            triggerInterval: 10,
            isIncremental: true
        )
        container.mainContext.insert(task)
        try container.mainContext.save()

        manager.start(modelContainer: container, syncCoordinator: coordinator, volumeMonitor: monitor)
        let initialTimerId = manager.activeTimerIdentity(for: task.id)
        #expect(initialTimerId != nil)

        // Calling refreshTasks() again with same interval preserves the existing Timer instance
        manager.refreshTasks()
        #expect(manager.activeTimerIdentity(for: task.id) == initialTimerId)

        // Changing interval recreates the Timer
        task.triggerInterval = 20
        try container.mainContext.save()
        manager.refreshTasks()
        let updatedTimerId = manager.activeTimerIdentity(for: task.id)
        #expect(updatedTimerId != nil)
        #expect(updatedTimerId != initialTimerId)

        // Disabling invalidates and removes the Timer
        task.isEnabled = false
        try container.mainContext.save()
        manager.refreshTasks()
        #expect(manager.activeTimerIdentity(for: task.id) == nil)
    }

    @Test
    func creatingWatcherDoesNotImmediatelyTriggerSync() async throws {
        let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let container = try AppDelegate.makeModelContainer(inMemory: true)
        let runner = RecordingSyncRunner()
        let coordinator = SyncCoordinator(modelContainer: container, runner: runner)
        let monitor = VolumeMonitor(startObserving: false)
        let manager = BackgroundSyncManager(settleDelay: .zero) { _, _ in true }
        defer {
            manager.stop()
            monitor.stop()
        }

        let task = SyncTaskDataModel(
            id: UUID(),
            name: "Realtime Task",
            sourcePath: tempDir.path,
            sourceBookmark: nil,
            destinationPath: tempDir.path + "_dst",
            destinationBookmark: nil,
            isEnabled: true,
            triggerType: .realtime,
            triggerDevicePath: nil,
            triggerInterval: nil,
            isIncremental: true
        )
        container.mainContext.insert(task)
        try container.mainContext.save()

        manager.start(modelContainer: container, syncCoordinator: coordinator, volumeMonitor: monitor)
        #expect(manager.activeWatcherPath(for: task.id) == tempDir.path)

        try? await Task.sleep(for: .milliseconds(50))
        #expect(runner.startedTaskIds.isEmpty)
    }

    @Test
    func volumeMountTriggersMatchingDeviceTaskOnlyWhenSourceAndDestinationAccessible() async throws {
        let baseDir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let localSource = baseDir.appendingPathComponent("LocalSource")
        let deviceMount = baseDir.appendingPathComponent("USBDrive")
        let deviceDest = deviceMount.appendingPathComponent("Backup")
        try FileManager.default.createDirectory(at: localSource, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: deviceDest, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: baseDir) }

        let accessibility = MutableAccessibilityBox()
        // Initially destination on external device is unmounted/inaccessible
        accessibility.setInaccessible([deviceMount.path, deviceDest.path])

        let container = try AppDelegate.makeModelContainer(inMemory: true)
        let runner = RecordingSyncRunner()
        let coordinator = SyncCoordinator(modelContainer: container, runner: runner)
        let monitor = VolumeMonitor(startObserving: false)
        let manager = BackgroundSyncManager(settleDelay: .zero) { path, _ in
            accessibility.isAccessible(path)
        }
        defer {
            manager.stop()
            monitor.stop()
        }

        let task = SyncTaskDataModel(
            id: UUID(),
            name: "Device Task",
            sourcePath: localSource.path,
            sourceBookmark: nil,
            destinationPath: deviceDest.path,
            destinationBookmark: nil,
            isEnabled: true,
            triggerType: .device,
            triggerDevicePath: deviceMount.path,
            triggerInterval: nil,
            isIncremental: true
        )
        container.mainContext.insert(task)
        try container.mainContext.save()

        manager.start(modelContainer: container, syncCoordinator: coordinator, volumeMonitor: monitor)
        #expect(manager.activeWatcherPath(for: task.id) == nil)

        // Mount event when destination is STILL inaccessible -> must NOT trigger sync
        accessibility.setInaccessible([deviceDest.path])
        monitor.simulateVolumeEvent(.mounted(deviceMount))
        try? await Task.sleep(for: .milliseconds(50))
        #expect(runner.startedTaskIds.isEmpty)

        // Mount event when device, source, and destination are all accessible -> triggers sync
        accessibility.setInaccessible([])
        monitor.simulateVolumeEvent(.mounted(deviceMount))
        await waitUntil { runner.startedTaskIds == [task.id] }
        #expect(runner.startedTaskIds == [task.id])
        #expect(manager.activeWatcherPath(for: task.id) == localSource.path)

        // Unmount clears the watcher once device/destination becomes inaccessible
        accessibility.setInaccessible([deviceMount.path, deviceDest.path])
        monitor.simulateVolumeEvent(.unmounted(deviceMount))
        #expect(manager.activeWatcherPath(for: task.id) == nil)
    }

    @Test
    func burstRealtimeChangesTriggerLeadingAndSingleTrailingCoalescedSync() async throws {
        let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let container = try AppDelegate.makeModelContainer(inMemory: true)
        let runner = RecordingSyncRunner()
        let coordinator = SyncCoordinator(modelContainer: container, runner: runner)
        let monitor = VolumeMonitor(startObserving: false)
        let manager = BackgroundSyncManager(
            settleDelay: .zero,
            realtimeThrottleInterval: .milliseconds(80)
        ) { _, _ in true }
        defer {
            manager.stop()
            monitor.stop()
        }

        let task = SyncTaskDataModel(
            id: UUID(),
            name: "Realtime Burst Task",
            sourcePath: tempDir.path,
            sourceBookmark: nil,
            destinationPath: tempDir.path + "_dst",
            destinationBookmark: nil,
            isEnabled: true,
            triggerType: .realtime,
            triggerDevicePath: nil,
            triggerInterval: nil,
            isIncremental: true
        )
        container.mainContext.insert(task)
        try container.mainContext.save()

        manager.start(modelContainer: container, syncCoordinator: coordinator, volumeMonitor: monitor)

        // Rapid burst within throttle interval: first triggers leading sync, remaining coalesce to ONE trailing sync.
        manager.simulateFileChange(for: task.id)
        await waitUntil { runner.startedTaskIds.count == 1 && !coordinator.isSyncing(taskId: task.id) }

        for _ in 0..<4 {
            manager.simulateFileChange(for: task.id)
            try? await Task.sleep(for: .milliseconds(10))
        }
        #expect(runner.startedTaskIds.count == 1)

        await waitUntil { runner.startedTaskIds.count == 2 }
        try? await Task.sleep(for: .milliseconds(120))
        #expect(runner.startedTaskIds == [task.id, task.id])
    }

    @Test
    func midSyncRealtimeChangeTriggersSingleFollowUpSyncOnCompletion() async throws {
        let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let container = try AppDelegate.makeModelContainer(inMemory: true)
        let runner = ControllableSyncRunner()
        let coordinator = SyncCoordinator(modelContainer: container, runner: runner)
        let monitor = VolumeMonitor(startObserving: false)
        let manager = BackgroundSyncManager(
            settleDelay: .zero,
            realtimeThrottleInterval: .milliseconds(80)
        ) { _, _ in true }
        defer {
            manager.stop()
            monitor.stop()
        }

        let task = SyncTaskDataModel(
            id: UUID(),
            name: "Realtime Mid-Sync Task",
            sourcePath: tempDir.path,
            sourceBookmark: nil,
            destinationPath: tempDir.path + "_dst",
            destinationBookmark: nil,
            isEnabled: true,
            triggerType: .realtime,
            triggerDevicePath: nil,
            triggerInterval: nil,
            isIncremental: true
        )
        container.mainContext.insert(task)
        try container.mainContext.save()

        manager.start(modelContainer: container, syncCoordinator: coordinator, volumeMonitor: monitor)

        manager.simulateFileChange(for: task.id)
        await waitUntil { runner.activeRunCount == 1 }
        #expect(runner.startedTaskIds == [task.id])

        // Changes arriving while sync is active mark needsResync instead of being dropped.
        manager.simulateFileChange(for: task.id)
        manager.simulateFileChange(for: task.id)
        #expect(runner.startedTaskIds.count == 1)

        // Completing the first run immediately triggers a single follow-up sync.
        runner.finishLatestRun(for: task.id, with: [.completed])
        await waitUntil { runner.startedTaskIds.count == 2 && runner.activeRunCount == 1 }
        #expect(runner.startedTaskIds == [task.id, task.id])

        runner.finishLatestRun(for: task.id, with: [.completed])
        await waitUntil { !coordinator.isSyncing(taskId: task.id) }
        try? await Task.sleep(for: .milliseconds(120))
        #expect(runner.startedTaskIds.count == 2)
    }

    @Test
    func userCancellationClearsPendingResyncAndDoesNotAutoRestart() async throws {
        let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let container = try AppDelegate.makeModelContainer(inMemory: true)
        let runner = ControllableSyncRunner()
        let coordinator = SyncCoordinator(modelContainer: container, runner: runner)
        let monitor = VolumeMonitor(startObserving: false)
        let manager = BackgroundSyncManager(
            settleDelay: .zero,
            realtimeThrottleInterval: .milliseconds(80)
        ) { _, _ in true }
        defer {
            manager.stop()
            monitor.stop()
        }

        let task = SyncTaskDataModel(
            id: UUID(),
            name: "Realtime Cancel Task",
            sourcePath: tempDir.path,
            sourceBookmark: nil,
            destinationPath: tempDir.path + "_dst",
            destinationBookmark: nil,
            isEnabled: true,
            triggerType: .realtime,
            triggerDevicePath: nil,
            triggerInterval: nil,
            isIncremental: true
        )
        container.mainContext.insert(task)
        try container.mainContext.save()

        manager.start(modelContainer: container, syncCoordinator: coordinator, volumeMonitor: monitor)

        manager.simulateFileChange(for: task.id)
        await waitUntil { runner.activeRunCount == 1 }

        // Mid-sync file change sets needsResync, then user cancels.
        manager.simulateFileChange(for: task.id)
        coordinator.cancelSync(taskId: task.id)
        runner.finishLatestRun(for: task.id, with: [.stopped])

        await waitUntil { !coordinator.isSyncing(taskId: task.id) }
        try? await Task.sleep(for: .milliseconds(150))

        #expect(runner.startedTaskIds == [task.id])
        #expect(task.lastRunStatus == .stopped)
    }

    @Test
    func setupWatcherPersistsRefreshedBookmarkOnceWithoutLoopOrWatcherRecreation() async throws {
        let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let staleBookmark = Data([0x01, 0x02])
        let refreshedBookmark = Data([0x03, 0x04])
        let secondStaleBookmark = Data([0x05, 0x06])
        let secondRefreshedBookmark = Data([0x07, 0x08])
        let resolverCount = Mutex(0)

        let container = try AppDelegate.makeModelContainer(inMemory: true)
        let runner = RecordingSyncRunner()
        let coordinator = SyncCoordinator(modelContainer: container, runner: runner)
        let monitor = VolumeMonitor(startObserving: false)
        let manager = BackgroundSyncManager(
            settleDelay: .zero,
            accessibilityChecker: { _, _ in true },
            bookmarkResolver: { path, bookmark in
                resolverCount.withLock { $0 += 1 }
                let refreshed: Data?
                if bookmark == staleBookmark {
                    refreshed = refreshedBookmark
                } else if bookmark == secondStaleBookmark {
                    refreshed = secondRefreshedBookmark
                } else {
                    refreshed = nil
                }
                return SecurityScopedBookmarkResolver.ResolvedAccess(
                    url: URL(fileURLWithPath: path),
                    isSecurityScoped: false,
                    refreshedBookmark: refreshed,
                    didResolveFromBookmark: true
                )
            }
        )
        defer {
            manager.stop()
            monitor.stop()
        }

        let task = SyncTaskDataModel(
            id: UUID(),
            name: "Refreshed Bookmark Watcher Task",
            sourcePath: tempDir.path,
            sourceBookmark: staleBookmark,
            destinationPath: tempDir.path + "_dst",
            destinationBookmark: nil,
            isEnabled: true,
            triggerType: .realtime,
            triggerDevicePath: nil,
            triggerInterval: nil,
            isIncremental: true
        )
        container.mainContext.insert(task)
        try container.mainContext.save()

        manager.start(modelContainer: container, syncCoordinator: coordinator, volumeMonitor: monitor)

        let initialWatcherId = manager.activeWatcherIdentity(for: task.id)
        #expect(initialWatcherId != nil)
        #expect(manager.activeWatcherPath(for: task.id) == tempDir.path)
        #expect(task.sourceBookmark == refreshedBookmark)
        #expect(resolverCount.withLock { $0 } == 1)

        // Allow any didSave-triggered refreshTasks() to run and confirm no loop occurs.
        try? await Task.sleep(for: .milliseconds(80))
        manager.refreshTasks()
        #expect(resolverCount.withLock { $0 } == 1)
        #expect(manager.activeWatcherIdentity(for: task.id) == initialWatcherId)

        // Updating bookmark externally for the same resolved path refreshes and keeps existing watcher alive.
        task.sourceBookmark = secondStaleBookmark
        try container.mainContext.save()
        await waitUntil { task.sourceBookmark == secondRefreshedBookmark }
        try? await Task.sleep(for: .milliseconds(80))

        #expect(task.sourceBookmark == secondRefreshedBookmark)
        #expect(resolverCount.withLock { $0 } == 2)
        #expect(manager.activeWatcherIdentity(for: task.id) == initialWatcherId)
    }

    @Test
    func runsDataOnlySavesDoNotInvokeAccessibilityOrBookmarkResolver() async throws {
        let baseDir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let sourceDir = baseDir.appendingPathComponent("Source")
        let deviceMount = baseDir.appendingPathComponent("USBDrive")
        let destDir = deviceMount.appendingPathComponent("Backup")
        try FileManager.default.createDirectory(at: sourceDir, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: destDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: baseDir) }

        let accessibilityCount = Mutex(0)
        let resolverCount = Mutex(0)

        let container = try AppDelegate.makeModelContainer(inMemory: true)
        let runner = RecordingSyncRunner()
        let coordinator = SyncCoordinator(modelContainer: container, runner: runner)
        let monitor = VolumeMonitor(startObserving: false)
        let manager = BackgroundSyncManager(
            settleDelay: .zero,
            saveCoalesceDelay: .milliseconds(20),
            accessibilityChecker: { _, _ in
                accessibilityCount.withLock { $0 += 1 }
                return true
            },
            bookmarkResolver: { path, _ in
                resolverCount.withLock { $0 += 1 }
                return SecurityScopedBookmarkResolver.ResolvedAccess(
                    url: URL(fileURLWithPath: path),
                    isSecurityScoped: false,
                    refreshedBookmark: nil,
                    didResolveFromBookmark: false
                )
            }
        )
        defer {
            manager.stop()
            monitor.stop()
        }

        let task = SyncTaskDataModel(
            id: UUID(),
            name: "Device History Task",
            sourcePath: sourceDir.path,
            sourceBookmark: nil,
            destinationPath: destDir.path,
            destinationBookmark: nil,
            isEnabled: true,
            triggerType: .device,
            triggerDevicePath: deviceMount.path,
            triggerInterval: nil,
            isIncremental: true
        )
        container.mainContext.insert(task)
        try container.mainContext.save()

        manager.start(modelContainer: container, syncCoordinator: coordinator, volumeMonitor: monitor)
        let baselineAccessibility = accessibilityCount.withLock { $0 }
        let baselineResolver = resolverCount.withLock { $0 }
        #expect(baselineAccessibility > 0)
        #expect(baselineResolver == 1)

        // Rapid saves modifying only run history / status fields must incur zero I/O checks.
        for index in 1...3 {
            let run = SyncRun(
                status: .success,
                startTime: Date(),
                endTime: Date(),
                message: "Completed #\(index)",
                progress: 1.0
            )
            task.applyCompletedRun(run)
            try container.mainContext.save()
        }

        try? await Task.sleep(for: .milliseconds(100))
        #expect(accessibilityCount.withLock { $0 } == baselineAccessibility)
        #expect(resolverCount.withLock { $0 } == baselineResolver)
    }

    @Test
    func scheduleChangeSavesCoalesceAndExecuteIOOffMainThread() async throws {
        let baseDir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let source1 = baseDir.appendingPathComponent("Source1")
        let source2 = baseDir.appendingPathComponent("Source2")
        let deviceMount = baseDir.appendingPathComponent("USBDrive")
        let destDir = deviceMount.appendingPathComponent("Backup")
        try FileManager.default.createDirectory(at: source1, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: source2, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: destDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: baseDir) }

        let accessibilityThreads = Mutex<[Bool]>([])
        let resolverPathsAndThreads = Mutex<[(path: String, isMainThread: Bool)]>([])

        let container = try AppDelegate.makeModelContainer(inMemory: true)
        let runner = RecordingSyncRunner()
        let coordinator = SyncCoordinator(modelContainer: container, runner: runner)
        let monitor = VolumeMonitor(startObserving: false)
        let manager = BackgroundSyncManager(
            settleDelay: .zero,
            saveCoalesceDelay: .milliseconds(60),
            accessibilityChecker: { _, _ in
                accessibilityThreads.withLock { $0.append(Thread.isMainThread) }
                return true
            },
            bookmarkResolver: { path, _ in
                resolverPathsAndThreads.withLock { $0.append((path, Thread.isMainThread)) }
                return SecurityScopedBookmarkResolver.ResolvedAccess(
                    url: URL(fileURLWithPath: path),
                    isSecurityScoped: false,
                    refreshedBookmark: nil,
                    didResolveFromBookmark: false
                )
            }
        )
        defer {
            manager.stop()
            monitor.stop()
        }

        let task = SyncTaskDataModel(
            id: UUID(),
            name: "Coalesced Off-Main Task",
            sourcePath: source1.path,
            sourceBookmark: nil,
            destinationPath: destDir.path,
            destinationBookmark: nil,
            isEnabled: true,
            triggerType: .device,
            triggerDevicePath: deviceMount.path,
            triggerInterval: nil,
            isIncremental: true
        )
        container.mainContext.insert(task)
        try container.mainContext.save()

        manager.start(modelContainer: container, syncCoordinator: coordinator, volumeMonitor: monitor)
        #expect(manager.activeWatcherPath(for: task.id) == source1.path)

        // Reset tracking after synchronous start().
        accessibilityThreads.withLock { $0.removeAll() }
        resolverPathsAndThreads.withLock { $0.removeAll() }

        // Rapid saves coalesce so only the final path (source2) is resolved off the main thread.
        let intermediateSource = baseDir.appendingPathComponent("Intermediate")
        try FileManager.default.createDirectory(at: intermediateSource, withIntermediateDirectories: true)
        task.sourcePath = intermediateSource.path
        try container.mainContext.save()
        task.sourcePath = source2.path
        try container.mainContext.save()

        await waitUntil { manager.activeWatcherPath(for: task.id) == source2.path }

        let recordedAccessibilityThreads = accessibilityThreads.withLock { $0 }
        let recordedResolves = resolverPathsAndThreads.withLock { $0 }
        #expect(!recordedAccessibilityThreads.isEmpty)
        #expect(recordedAccessibilityThreads.allSatisfy { !$0 })
        #expect(recordedResolves.count == 1)
        #expect(recordedResolves.first?.path == source2.path)
        #expect(recordedResolves.first?.isMainThread == false)
    }

    @Test
    func userStoppingManualSyncCancelsArmedTrailingRealtimeTask() async throws {
        let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let container = try AppDelegate.makeModelContainer(inMemory: true)
        let runner = ControllableSyncRunner()
        let coordinator = SyncCoordinator(modelContainer: container, runner: runner)
        let monitor = VolumeMonitor(startObserving: false)
        let manager = BackgroundSyncManager(
            settleDelay: .zero,
            realtimeThrottleInterval: .milliseconds(120)
        ) { _, _ in true }
        defer {
            manager.stop()
            monitor.stop()
        }

        let task = SyncTaskDataModel(
            id: UUID(),
            name: "Trailing Cancel Race Task",
            sourcePath: tempDir.path,
            sourceBookmark: nil,
            destinationPath: tempDir.path + "_dst",
            destinationBookmark: nil,
            isEnabled: true,
            triggerType: .realtime,
            triggerDevicePath: nil,
            triggerInterval: nil,
            isIncremental: true
        )
        container.mainContext.insert(task)
        try container.mainContext.save()

        manager.start(modelContainer: container, syncCoordinator: coordinator, volumeMonitor: monitor)

        // 1. Complete Sync #1 to arm the throttle window.
        manager.simulateFileChange(for: task.id)
        await waitUntil { runner.activeRunCount == 1 }
        runner.finishLatestRun(for: task.id, with: [.completed])
        await waitUntil { !coordinator.isSyncing(taskId: task.id) }
        #expect(runner.startedTaskIds.count == 1)

        // 2. File change arrives inside throttle window, arming trailingSyncTasks[task.id].
        manager.simulateFileChange(for: task.id)
        #expect(runner.startedTaskIds.count == 1)

        // 3. Before the trailing timer fires, user starts Sync #2 manually and cancels it (.stopped).
        coordinator.startSync(taskId: task.id)
        await waitUntil { runner.startedTaskIds.count == 2 && runner.activeRunCount == 1 }
        coordinator.cancelSync(taskId: task.id)
        runner.finishLatestRun(for: task.id, with: [.stopped])
        await waitUntil { !coordinator.isSyncing(taskId: task.id) }

        // 4. Wait past realtimeThrottleInterval: armed trailing task must NOT fire after user stopped sync.
        try? await Task.sleep(for: .milliseconds(200))
        #expect(runner.startedTaskIds.count == 2)
        #expect(task.lastRunStatus == .stopped)
    }

    @Test
    func mountTriggerSurvivesUnmountedRefreshDuringSettleDelayWithMatchingAndNilURL() async throws {
        let baseDir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let localSource = baseDir.appendingPathComponent("LocalSource")
        let deviceMount = baseDir.appendingPathComponent("USBDrive")
        let otherMount = baseDir.appendingPathComponent("OtherDrive")
        let deviceDest = deviceMount.appendingPathComponent("Backup")
        try FileManager.default.createDirectory(at: localSource, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: deviceDest, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: otherMount, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: baseDir) }

        for mountedURL in [Optional(deviceMount), nil] {
            let accessibility = MutableAccessibilityBox()
            accessibility.setInaccessible([deviceMount.path, deviceDest.path])

            let container = try AppDelegate.makeModelContainer(inMemory: true)
            let runner = RecordingSyncRunner()
            let coordinator = SyncCoordinator(modelContainer: container, runner: runner)
            let monitor = VolumeMonitor(startObserving: false)
            let manager = BackgroundSyncManager(settleDelay: .milliseconds(80)) { path, _ in
                accessibility.isAccessible(path)
            }
            defer {
                manager.stop()
                monitor.stop()
            }

            let task = SyncTaskDataModel(
                id: UUID(),
                name: "Device Settle Race Task",
                sourcePath: localSource.path,
                sourceBookmark: nil,
                destinationPath: deviceDest.path,
                destinationBookmark: nil,
                isEnabled: true,
                triggerType: .device,
                triggerDevicePath: deviceMount.path,
                triggerInterval: nil,
                isIncremental: true
            )
            container.mainContext.insert(task)
            try container.mainContext.save()

            manager.start(modelContainer: container, syncCoordinator: coordinator, volumeMonitor: monitor)
            #expect(manager.activeWatcherPath(for: task.id) == nil)

            // Device becomes accessible and mount event begins settling.
            accessibility.setInaccessible([])
            monitor.simulateVolumeEvent(.mounted(mountedURL))

            // During settleDelay, an unrelated unmount calls refreshTasks() synchronously,
            // setting up the watcher and bumping reconcileGeneration.
            try? await Task.sleep(for: .milliseconds(20))
            monitor.simulateVolumeEvent(.unmounted(otherMount))
            #expect(manager.activeWatcherPath(for: task.id) == localSource.path)
            #expect(runner.startedTaskIds.isEmpty)

            // Once settleDelay finishes, the mount trigger still fires despite the interleaved watcher setup.
            await waitUntil { runner.startedTaskIds == [task.id] }
            #expect(runner.startedTaskIds == [task.id])
        }
    }

    @Test
    func mountTriggerSurvivesConcurrentUnmountedAndDidSaveReconcilesWhileInFlight() async throws {
        let baseDir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let localSource = baseDir.appendingPathComponent("LocalSource")
        let deviceMount = baseDir.appendingPathComponent("USBDrive")
        let otherMount = baseDir.appendingPathComponent("OtherDrive")
        let deviceDest = deviceMount.appendingPathComponent("Backup")
        try FileManager.default.createDirectory(at: localSource, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: deviceDest, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: otherMount, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: baseDir) }

        // Case 1: .unmounted (refreshTasks) bumps reconcileGeneration while mountTask's detached reconcile is in-flight.
        do {
            let accessibility = MutableAccessibilityBox()
            accessibility.setInaccessible([deviceMount.path, deviceDest.path])
            let gate = DispatchSemaphore(value: 0)
            let resolverCalls = Mutex(0)
            let enteredState = Mutex<(entered: Bool, continuation: CheckedContinuation<Void, Never>?)>((false, nil))

            let container = try AppDelegate.makeModelContainer(inMemory: true)
            let runner = RecordingSyncRunner()
            let coordinator = SyncCoordinator(modelContainer: container, runner: runner)
            let monitor = VolumeMonitor(startObserving: false)
            let manager = BackgroundSyncManager(
                settleDelay: .zero,
                accessibilityChecker: { path, _ in accessibility.isAccessible(path) },
                bookmarkResolver: { path, _ in
                    let callNumber = resolverCalls.withLock { count -> Int in
                        count += 1
                        return count
                    }
                    if callNumber == 1 {
                        let cont = enteredState.withLock { state -> CheckedContinuation<Void, Never>? in
                            state.entered = true
                            let c = state.continuation
                            state.continuation = nil
                            return c
                        }
                        cont?.resume()
                        _ = gate.wait(timeout: .now() + .seconds(2))
                    }
                    return SecurityScopedBookmarkResolver.ResolvedAccess(
                        url: URL(fileURLWithPath: path),
                        isSecurityScoped: false,
                        refreshedBookmark: nil,
                        didResolveFromBookmark: false
                    )
                }
            )
            defer {
                gate.signal()
                manager.stop()
                monitor.stop()
            }

            let task = SyncTaskDataModel(
                id: UUID(),
                name: "In-Flight Mount vs Unmount",
                sourcePath: localSource.path,
                sourceBookmark: nil,
                destinationPath: deviceDest.path,
                destinationBookmark: nil,
                isEnabled: true,
                triggerType: .device,
                triggerDevicePath: deviceMount.path,
                triggerInterval: nil,
                isIncremental: true
            )
            container.mainContext.insert(task)
            try container.mainContext.save()

            manager.start(modelContainer: container, syncCoordinator: coordinator, volumeMonitor: monitor)

            accessibility.setInaccessible([])
            monitor.simulateVolumeEvent(.mounted(deviceMount))

            await withCheckedContinuation { continuation in
                let already = enteredState.withLock { state -> Bool in
                    if state.entered { return true }
                    state.continuation = continuation
                    return false
                }
                if already { continuation.resume() }
            }

            // Interrupt with .unmounted -> refreshTasks() bumps reconcileGeneration and consumes pending mount trigger.
            monitor.simulateVolumeEvent(.unmounted(otherMount))
            gate.signal()

            await waitUntil { runner.startedTaskIds == [task.id] }
            try? await Task.sleep(for: .milliseconds(50))
            #expect(runner.startedTaskIds == [task.id])
        }

        // Case 2: ModelContext.didSave (reconcileFromStoreOffMainThread) bumps reconcileGeneration while mountTask is in-flight.
        do {
            let accessibility = MutableAccessibilityBox()
            accessibility.setInaccessible([deviceMount.path, deviceDest.path])
            let gate = DispatchSemaphore(value: 0)
            let resolverCalls = Mutex(0)
            let firstEntered = Mutex<(ready: Bool, cont: CheckedContinuation<Void, Never>?)>((false, nil))
            let secondEntered = Mutex<(ready: Bool, cont: CheckedContinuation<Void, Never>?)>((false, nil))

            let container = try AppDelegate.makeModelContainer(inMemory: true)
            let runner = RecordingSyncRunner()
            let coordinator = SyncCoordinator(modelContainer: container, runner: runner)
            let monitor = VolumeMonitor(startObserving: false)
            let manager = BackgroundSyncManager(
                settleDelay: .zero,
                saveCoalesceDelay: .milliseconds(20),
                accessibilityChecker: { path, _ in accessibility.isAccessible(path) },
                bookmarkResolver: { path, _ in
                    let callNumber = resolverCalls.withLock { count -> Int in
                        count += 1
                        return count
                    }
                    if callNumber == 1 {
                        let cont = firstEntered.withLock { state -> CheckedContinuation<Void, Never>? in
                            state.ready = true
                            let c = state.cont
                            state.cont = nil
                            return c
                        }
                        cont?.resume()
                        _ = gate.wait(timeout: .now() + .seconds(2))
                    } else if callNumber == 2 {
                        let cont = secondEntered.withLock { state -> CheckedContinuation<Void, Never>? in
                            state.ready = true
                            let c = state.cont
                            state.cont = nil
                            return c
                        }
                        cont?.resume()
                    }
                    return SecurityScopedBookmarkResolver.ResolvedAccess(
                        url: URL(fileURLWithPath: path),
                        isSecurityScoped: false,
                        refreshedBookmark: nil,
                        didResolveFromBookmark: false
                    )
                }
            )
            defer {
                gate.signal()
                manager.stop()
                monitor.stop()
            }

            let deviceTask = SyncTaskDataModel(
                id: UUID(),
                name: "In-Flight Mount vs didSave",
                sourcePath: localSource.path,
                sourceBookmark: nil,
                destinationPath: deviceDest.path,
                destinationBookmark: nil,
                isEnabled: true,
                triggerType: .device,
                triggerDevicePath: deviceMount.path,
                triggerInterval: nil,
                isIncremental: true
            )
            let intervalTask = SyncTaskDataModel(
                id: UUID(),
                name: "Unrelated Interval Task",
                sourcePath: localSource.path,
                sourceBookmark: nil,
                destinationPath: otherMount.path,
                destinationBookmark: nil,
                isEnabled: true,
                triggerType: .interval,
                triggerDevicePath: nil,
                triggerInterval: 10,
                isIncremental: true
            )
            container.mainContext.insert(deviceTask)
            container.mainContext.insert(intervalTask)
            try container.mainContext.save()

            manager.start(modelContainer: container, syncCoordinator: coordinator, volumeMonitor: monitor)

            accessibility.setInaccessible([])
            monitor.simulateVolumeEvent(.mounted(nil))

            await withCheckedContinuation { continuation in
                let already = firstEntered.withLock { state -> Bool in
                    if state.ready { return true }
                    state.cont = continuation
                    return false
                }
                if already { continuation.resume() }
            }

            // Trigger ModelContext.didSave so reconcileFromStoreOffMainThread() supersedes mountTask's generation.
            intervalTask.triggerInterval = 20
            try container.mainContext.save()

            await withCheckedContinuation { continuation in
                let already = secondEntered.withLock { state -> Bool in
                    if state.ready { return true }
                    state.cont = continuation
                    return false
                }
                if already { continuation.resume() }
            }

            gate.signal()

            await waitUntil { runner.startedTaskIds == [deviceTask.id] }
            try? await Task.sleep(for: .milliseconds(50))
            #expect(runner.startedTaskIds == [deviceTask.id])
        }
    }

    @Test
    func midSyncChangeFollowedByCancelAndCompletedDoesNotTriggerFollowUpResync() async throws {
        let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let container = try AppDelegate.makeModelContainer(inMemory: true)
        let runner = ControllableSyncRunner()
        let coordinator = SyncCoordinator(modelContainer: container, runner: runner)
        let monitor = VolumeMonitor(startObserving: false)
        let manager = BackgroundSyncManager(
            settleDelay: .zero,
            realtimeThrottleInterval: .milliseconds(80)
        ) { _, _ in true }
        defer {
            manager.stop()
            monitor.stop()
        }

        let task = SyncTaskDataModel(
            id: UUID(),
            name: "Cancel Then Completed Task",
            sourcePath: tempDir.path,
            sourceBookmark: nil,
            destinationPath: tempDir.path + "_dst",
            destinationBookmark: nil,
            isEnabled: true,
            triggerType: .realtime,
            triggerDevicePath: nil,
            triggerInterval: nil,
            isIncremental: true
        )
        container.mainContext.insert(task)
        try container.mainContext.save()

        manager.start(modelContainer: container, syncCoordinator: coordinator, volumeMonitor: monitor)

        manager.simulateFileChange(for: task.id)
        await waitUntil { runner.activeRunCount == 1 }

        // Mid-sync change queues needsResync, user cancels, then runner still finishes with exit 0 (.completed).
        manager.simulateFileChange(for: task.id)
        coordinator.cancelSync(taskId: task.id)
        runner.finishLatestRun(for: task.id, with: [.completed])

        await waitUntil { !coordinator.isSyncing(taskId: task.id) }
        try? await Task.sleep(for: .milliseconds(150))

        #expect(runner.startedTaskIds == [task.id])
        #expect(task.lastRunStatus == .success)
    }

    @Test
    func midSyncChangeFollowedByFailureDoesNotTriggerImmediateFollowUpResync() async throws {
        let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let container = try AppDelegate.makeModelContainer(inMemory: true)
        let runner = ControllableSyncRunner()
        let coordinator = SyncCoordinator(modelContainer: container, runner: runner)
        let monitor = VolumeMonitor(startObserving: false)
        let manager = BackgroundSyncManager(
            settleDelay: .zero,
            realtimeThrottleInterval: .milliseconds(80)
        ) { _, _ in true }
        defer {
            manager.stop()
            monitor.stop()
        }

        let task = SyncTaskDataModel(
            id: UUID(),
            name: "Mid-Sync Failure Task",
            sourcePath: tempDir.path,
            sourceBookmark: nil,
            destinationPath: tempDir.path + "_dst",
            destinationBookmark: nil,
            isEnabled: true,
            triggerType: .realtime,
            triggerDevicePath: nil,
            triggerInterval: nil,
            isIncremental: true
        )
        container.mainContext.insert(task)
        try container.mainContext.save()

        manager.start(modelContainer: container, syncCoordinator: coordinator, volumeMonitor: monitor)

        manager.simulateFileChange(for: task.id)
        await waitUntil { runner.activeRunCount == 1 }

        manager.simulateFileChange(for: task.id)
        runner.finishLatestRun(
            for: task.id,
            with: [.failed(.processFailed(exitCode: 1, stderr: "destination failed"))]
        )

        await waitUntil { !coordinator.isSyncing(taskId: task.id) }
        try? await Task.sleep(for: .milliseconds(150))

        #expect(runner.startedTaskIds == [task.id])
        #expect(task.lastRunStatus == .error)
    }
}
