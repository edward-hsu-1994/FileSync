//
//  BackgroundSyncManagerTests.swift
//  FileSyncTests
//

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
}
