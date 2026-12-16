//
//  SyncCoordinatorTests.swift
//  FileSyncTests
//

import Foundation
import SwiftData
import Synchronization
import Testing
@testable import FileSync

private nonisolated final class MockSyncProcessRunner: SyncProcessRunning, Sendable {
    enum Behavior: Sendable {
        case emitAndFinish([SyncExecutionEvent])
        case waitUntilFinished
    }

    private struct State {
        var behavior: Behavior
        var startedRequests: [SyncExecutionRequest] = []
        var cancelledRunTokens: [UUID] = []
        var activeContinuations: [UUID: CheckedContinuation<Void, Never>] = [:]
        var eventHandlers: [UUID: @Sendable (SyncExecutionEvent) -> Void] = [:]
    }

    private let state: Mutex<State>

    init(behavior: Behavior = .emitAndFinish([.completed])) {
        self.state = Mutex(State(behavior: behavior))
    }

    var startedRequests: [SyncExecutionRequest] {
        state.withLock { $0.startedRequests }
    }

    var cancelledRunTokens: [UUID] {
        state.withLock { $0.cancelledRunTokens }
    }

    func run(request: SyncExecutionRequest, onEvent: @escaping @Sendable (SyncExecutionEvent) -> Void) async {
        let behavior = state.withLock { state -> Behavior in
            state.startedRequests.append(request)
            return state.behavior
        }

        switch behavior {
        case .emitAndFinish(let events):
            for event in events {
                onEvent(event)
            }

        case .waitUntilFinished:
            await withCheckedContinuation { continuation in
                state.withLock { state in
                    state.eventHandlers[request.runToken] = onEvent
                    state.activeContinuations[request.runToken] = continuation
                }
            }
        }
    }

    func cancel(runToken: UUID) {
        state.withLock { state in
            state.cancelledRunTokens.append(runToken)
        }
    }

    func finishRun(runToken: UUID, with events: [SyncExecutionEvent]) {
        let (handler, continuation) = state.withLock { state -> ((@Sendable (SyncExecutionEvent) -> Void)?, CheckedContinuation<Void, Never>?) in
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

    func finishRun(taskId: UUID, with events: [SyncExecutionEvent]) {
        let runToken = state.withLock { state in
            state.startedRequests.last(where: { $0.taskId == taskId && state.activeContinuations[$0.runToken] != nil })?.runToken
        }
        if let runToken {
            finishRun(runToken: runToken, with: events)
        }
    }
}

private nonisolated final class RecordingRsyncProcessRunner: SyncProcessRunning, Sendable {
    private let underlying = RsyncProcessRunner()
    private let recordedRequests = Mutex<[SyncExecutionRequest]>([])
    private let onRunReturned: Mutex<(@Sendable () -> Void)?>

    init(onRunReturned: (@Sendable () -> Void)? = nil) {
        self.onRunReturned = Mutex(onRunReturned)
    }

    var startedRequests: [SyncExecutionRequest] {
        recordedRequests.withLock { $0 }
    }

    var cancelledRunTokenCount: Int {
        underlying.cancelledRunTokenCount
    }

    func setOnRunReturned(_ handler: (@Sendable () -> Void)?) {
        onRunReturned.withLock { $0 = handler }
    }

    func run(request: SyncExecutionRequest, onEvent: @escaping @Sendable (SyncExecutionEvent) -> Void) async {
        recordedRequests.withLock { $0.append(request) }
        await underlying.run(request: request, onEvent: onEvent)
        onRunReturned.withLock { $0 }?()
    }

    func cancel(runToken: UUID) {
        underlying.cancel(runToken: runToken)
    }

    func clearCancellation(runToken: UUID) {
        underlying.clearCancellation(runToken: runToken)
    }
}

@MainActor
struct SyncCoordinatorTests {
    private func makeTask(
        in container: ModelContainer,
        id: UUID = UUID(),
        name: String = "Test Task",
        isEnabled: Bool = true,
        sourceBookmark: Data? = nil,
        destinationBookmark: Data? = nil,
        runs: [SyncRun] = []
    ) throws -> SyncTaskDataModel {
        let model = SyncTaskDataModel(
            id: id,
            name: name,
            sourcePath: "/tmp/src",
            sourceBookmark: sourceBookmark,
            destinationPath: "/tmp/dst",
            destinationBookmark: destinationBookmark,
            isEnabled: isEnabled,
            triggerType: .manual,
            triggerDevicePath: nil,
            triggerInterval: nil,
            isIncremental: true,
            runsData: SyncTaskDataModel.encodeRuns(runs)
        )
        container.mainContext.insert(model)
        try container.mainContext.save()
        return model
    }

    private func waitUntil(timeout: Duration = .seconds(2), condition: () -> Bool) async {
        let clock = ContinuousClock()
        let deadline = clock.now + timeout
        while !condition() && clock.now < deadline {
            try? await Task.sleep(for: .milliseconds(10))
        }
    }

    @Test
    func disabledTaskDoesNotStart() async throws {
        let container = try AppDelegate.makeModelContainer(inMemory: true)
        let task = try makeTask(in: container, isEnabled: false)
        let runner = MockSyncProcessRunner()
        let coordinator = SyncCoordinator(modelContainer: container, runner: runner)

        coordinator.startSync(taskId: task.id)
        try? await Task.sleep(for: .milliseconds(30))

        #expect(coordinator.isSyncing(taskId: task.id) == false)
        #expect(runner.startedRequests.isEmpty)
    }

    @Test
    func transitionsIdleToSyncingToSuccessAndUpdatesBookmarksIndependently() async throws {
        let container = try AppDelegate.makeModelContainer(inMemory: true)
        let originalTargetBookmark = Data([0xAA, 0xBB])
        let refreshedSourceBookmark = Data([0x11, 0x22])
        let task = try makeTask(
            in: container,
            sourceBookmark: Data([0x01]),
            destinationBookmark: originalTargetBookmark
        )
        let runner = MockSyncProcessRunner(behavior: .waitUntilFinished)
        let coordinator = SyncCoordinator(modelContainer: container, runner: runner)

        coordinator.startSync(taskId: task.id)
        #expect(coordinator.isSyncing(taskId: task.id))
        #expect(coordinator.activeStatus(for: task.id)?.status == .syncing)

        await waitUntil { !runner.startedRequests.isEmpty }

        // Duplicate start guard while active
        coordinator.startSync(taskId: task.id)
        #expect(runner.startedRequests.count == 1)

        runner.finishRun(taskId: task.id, with: [
            .sourceBookmarkRefreshed(bookmark: refreshedSourceBookmark, path: "/tmp/resolved-src"),
            .progress(0.5),
            .syncingFile("report.txt"),
            .completed
        ])

        await waitUntil { !coordinator.isSyncing(taskId: task.id) }

        #expect(coordinator.activeStatus(for: task.id) == nil)
        #expect(task.sourceBookmark == refreshedSourceBookmark)
        #expect(task.sourcePath == "/tmp/resolved-src")
        #expect(task.destinationBookmark == originalTargetBookmark)
        #expect(task.lastRunStatus == .success)
        #expect(task.lastRunMessage == L10n.syncCompleted)
        #expect(task.lastSyncedTime != nil)
        #expect(task.decodedRuns().count == 1)
        #expect(task.decodedRuns().first?.progress == 1.0)
    }

    @Test
    func transitionsToErrorOnFailure() async throws {
        let container = try AppDelegate.makeModelContainer(inMemory: true)
        let task = try makeTask(in: container)
        let error = SyncExecutionError.processFailed(exitCode: 23, stderr: "permission denied")
        let runner = MockSyncProcessRunner(behavior: .emitAndFinish([.failed(error)]))
        let coordinator = SyncCoordinator(modelContainer: container, runner: runner)

        coordinator.startSync(taskId: task.id)
        await waitUntil { !coordinator.isSyncing(taskId: task.id) }

        #expect(task.lastRunStatus == .error)
        #expect(task.lastRunMessage == "permission denied")
        #expect(task.decodedRuns().count == 1)
        #expect(task.decodedRuns().first?.status == .error)
    }

    @Test
    func cancellationGuardsDuplicateStartWhileCancellingAndPersistsSingleStoppedRun() async throws {
        let container = try AppDelegate.makeModelContainer(inMemory: true)
        let task = try makeTask(in: container)
        let runner = MockSyncProcessRunner(behavior: .waitUntilFinished)
        let coordinator = SyncCoordinator(modelContainer: container, runner: runner)

        coordinator.startSync(taskId: task.id)
        await waitUntil { !runner.startedRequests.isEmpty }

        let startedToken = try #require(runner.startedRequests.first?.runToken)
        coordinator.cancelSync(taskId: task.id)
        #expect(coordinator.activeStatus(for: task.id)?.isCancelling == true)
        #expect(coordinator.activeStatus(for: task.id)?.message == L10n.statusStopped)
        #expect(runner.cancelledRunTokens == [startedToken])

        // Duplicate start MUST still be blocked while cancelling
        coordinator.startSync(taskId: task.id)
        // Duplicate cancel is also ignored
        coordinator.cancelSync(taskId: task.id)
        #expect(runner.startedRequests.count == 1)
        #expect(runner.cancelledRunTokens.count == 1)

        // Runner finishes with .stopped
        runner.finishRun(taskId: task.id, with: [.stopped])
        await waitUntil { !coordinator.isSyncing(taskId: task.id) }

        #expect(task.lastRunStatus == .stopped)
        #expect(task.lastRunMessage == L10n.statusStopped)
        let persistedRuns = task.decodedRuns()
        #expect(persistedRuns.count == 1)
        #expect(persistedRuns.first?.status == .stopped)
        #expect(persistedRuns.first?.message == L10n.statusStopped)
    }

    @Test
    func targetBookmarkRefreshedUpdatesOnlyTargetBookmark() async throws {
        let container = try AppDelegate.makeModelContainer(inMemory: true)
        let originalSourceBookmark = Data([0x10])
        let refreshedTargetBookmark = Data([0x99])
        let task = try makeTask(
            in: container,
            sourceBookmark: originalSourceBookmark,
            destinationBookmark: Data([0x20])
        )
        let runner = MockSyncProcessRunner(behavior: .emitAndFinish([
            .targetBookmarkRefreshed(bookmark: refreshedTargetBookmark, path: nil),
            .completed
        ]))
        let coordinator = SyncCoordinator(modelContainer: container, runner: runner)

        coordinator.startSync(taskId: task.id)
        await waitUntil { !coordinator.isSyncing(taskId: task.id) }

        #expect(task.sourceBookmark == originalSourceBookmark)
        #expect(task.destinationBookmark == refreshedTargetBookmark)
        #expect(task.destinationPath == "/tmp/dst")
    }

    @Test
    func reconcileOnLaunchRecoversStaleSyncingAndBackfillsLegacySummaryFields() async throws {
        let container = try AppDelegate.makeModelContainer(inMemory: true)
        let staleTask = try makeTask(
            in: container,
            name: "Stale Task",
            runs: [
                SyncRun(status: .syncing, startTime: Date(timeIntervalSince1970: 100), endTime: nil, message: "Syncing...", progress: 0.4)
            ]
        )

        let legacyEnd = Date(timeIntervalSince1970: 500)
        let legacyTask = SyncTaskDataModel(
            id: UUID(),
            name: "Legacy Task",
            sourcePath: "/tmp/s",
            sourceBookmark: nil,
            destinationPath: "/tmp/d",
            destinationBookmark: nil,
            isEnabled: true,
            triggerType: .manual,
            triggerDevicePath: nil,
            triggerInterval: nil,
            isIncremental: true,
            runsData: SyncTaskDataModel.encodeRuns([
                SyncRun(status: .success, startTime: Date(timeIntervalSince1970: 450), endTime: legacyEnd, message: "Completed", progress: 1.0)
            ]),
            lastRunStatus: .idle,
            lastRunMessage: nil,
            lastSyncedTime: nil
        )
        container.mainContext.insert(legacyTask)

        let emptySyncingTask = SyncTaskDataModel(
            id: UUID(),
            name: "Empty Stale",
            sourcePath: "/tmp/s",
            sourceBookmark: nil,
            destinationPath: "/tmp/d",
            destinationBookmark: nil,
            isEnabled: true,
            triggerType: .manual,
            triggerDevicePath: nil,
            triggerInterval: nil,
            isIncremental: true,
            runsData: Data(),
            lastRunStatus: .syncing,
            lastRunMessage: "Preparing...",
            lastSyncedTime: nil
        )
        container.mainContext.insert(emptySyncingTask)
        try container.mainContext.save()

        let coordinator = SyncCoordinator(modelContainer: container, runner: MockSyncProcessRunner())
        coordinator.reconcileOnLaunch()

        #expect(staleTask.lastRunStatus == .stopped)
        #expect(staleTask.lastRunMessage == L10n.statusStopped)
        #expect(staleTask.decodedRuns().first?.status == .stopped)
        #expect(staleTask.decodedRuns().first?.endTime != nil)

        #expect(legacyTask.lastRunStatus == .success)
        #expect(legacyTask.lastRunMessage == "Completed")
        #expect(legacyTask.lastSyncedTime == legacyEnd)

        #expect(emptySyncingTask.lastRunStatus == .stopped)
        #expect(emptySyncingTask.lastRunMessage == L10n.statusStopped)
    }

    @Test
    func sameTurnCancelBeforeRunnerStartsPersistsStoppedWithoutInvokingRunner() async throws {
        let container = try AppDelegate.makeModelContainer(inMemory: true)
        let task = try makeTask(in: container)
        let runner = MockSyncProcessRunner(behavior: .waitUntilFinished)
        let coordinator = SyncCoordinator(modelContainer: container, runner: runner)

        coordinator.startSync(taskId: task.id)
        coordinator.cancelSync(taskId: task.id)

        await waitUntil { !coordinator.isSyncing(taskId: task.id) }

        #expect(coordinator.activeStatus(for: task.id) == nil)
        #expect(runner.startedRequests.isEmpty)
        #expect(task.lastRunStatus == .stopped)
        #expect(task.lastRunMessage == L10n.statusStopped)
        let runs = task.decodedRuns()
        #expect(runs.count == 1)
        #expect(runs.first?.status == .stopped)
        #expect(runs.first?.message == L10n.statusStopped)
    }

    @Test
    func cancellingStillPersistsSuccessWhenRunnerReportsCompleted() async throws {
        let container = try AppDelegate.makeModelContainer(inMemory: true)
        let task = try makeTask(in: container)
        let runner = MockSyncProcessRunner(behavior: .waitUntilFinished)
        let coordinator = SyncCoordinator(modelContainer: container, runner: runner)

        coordinator.startSync(taskId: task.id)
        await waitUntil { !runner.startedRequests.isEmpty }

        coordinator.cancelSync(taskId: task.id)
        #expect(coordinator.activeStatus(for: task.id)?.isCancelling == true)

        runner.finishRun(taskId: task.id, with: [.completed])
        await waitUntil { !coordinator.isSyncing(taskId: task.id) }

        #expect(coordinator.activeStatus(for: task.id) == nil)
        #expect(task.lastRunStatus == .success)
        #expect(task.lastRunMessage == L10n.syncCompleted)
        #expect(task.lastSyncedTime != nil)
        let runs = task.decodedRuns()
        #expect(runs.count == 1)
        #expect(runs.first?.status == .success)
        #expect(runs.first?.message == L10n.syncCompleted)
        #expect(runs.first?.progress == 1.0)
    }

    @Test
    func cancellingNormalizesFailedTerminalEventToStopped() async throws {
        let container = try AppDelegate.makeModelContainer(inMemory: true)
        let task = try makeTask(in: container)
        let runner = MockSyncProcessRunner(behavior: .waitUntilFinished)
        let coordinator = SyncCoordinator(modelContainer: container, runner: runner)

        coordinator.startSync(taskId: task.id)
        await waitUntil { !runner.startedRequests.isEmpty }

        coordinator.cancelSync(taskId: task.id)
        #expect(coordinator.activeStatus(for: task.id)?.isCancelling == true)

        runner.finishRun(taskId: task.id, with: [.failed(.processFailed(exitCode: 1, stderr: "aborted"))])
        await waitUntil { !coordinator.isSyncing(taskId: task.id) }

        #expect(coordinator.activeStatus(for: task.id) == nil)
        #expect(task.lastRunStatus == .stopped)
        #expect(task.lastRunMessage == L10n.statusStopped)
        #expect(task.lastSyncedTime == nil)
        let runs = task.decodedRuns()
        #expect(runs.count == 1)
        #expect(runs.first?.status == .stopped)
        #expect(runs.first?.message == L10n.statusStopped)
    }

    private func makeRealRunnerDirectoryFixtures() throws -> (baseURL: URL, srcURL: URL, dstURL: URL) {
        let baseURL = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("FileSyncCoordinatorRunnerTests-\(UUID().uuidString)")
        let srcURL = baseURL.appendingPathComponent("src")
        let dstURL = baseURL.appendingPathComponent("dst")

        try FileManager.default.createDirectory(at: srcURL, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: dstURL, withIntermediateDirectories: true)
        try "sample".write(to: srcURL.appendingPathComponent("sample.txt"), atomically: true, encoding: .utf8)

        return (baseURL, srcURL, dstURL)
    }

    @Test
    func realRunnerSameTurnCancelPersistsStoppedAndAllowsSubsequentRunToSucceed() async throws {
        let fixtures = try makeRealRunnerDirectoryFixtures()
        defer { try? FileManager.default.removeItem(at: fixtures.baseURL) }

        let container = try AppDelegate.makeModelContainer(inMemory: true)
        let task = SyncTaskDataModel(
            id: UUID(),
            name: "Real Runner Same-Turn Cancel",
            sourcePath: fixtures.srcURL.path,
            sourceBookmark: nil,
            destinationPath: fixtures.dstURL.path,
            destinationBookmark: nil,
            isEnabled: true,
            triggerType: .manual,
            triggerDevicePath: nil,
            triggerInterval: nil,
            isIncremental: true
        )
        container.mainContext.insert(task)
        try container.mainContext.save()

        let runner = RecordingRsyncProcessRunner()
        let coordinator = SyncCoordinator(modelContainer: container, runner: runner)

        // Same-turn startSync + cancelSync cancels via runToken before runner.run() is invoked.
        coordinator.startSync(taskId: task.id)
        coordinator.cancelSync(taskId: task.id)
        await waitUntil { !coordinator.isSyncing(taskId: task.id) }

        #expect(task.lastRunStatus == .stopped)
        #expect(task.lastRunMessage == L10n.statusStopped)
        #expect(runner.startedRequests.isEmpty)

        // Next startSync gets a fresh runToken and must run bundled rsync to .success instead of immediately stopping.
        coordinator.startSync(taskId: task.id)
        await waitUntil { !coordinator.isSyncing(taskId: task.id) }

        #expect(runner.startedRequests.count == 1)
        #expect(task.lastRunStatus == .success)
        #expect(task.lastRunMessage == L10n.syncCompleted)
        #expect(FileManager.default.fileExists(atPath: fixtures.dstURL.appendingPathComponent("sample.txt").path))
        let runs = task.decodedRuns()
        #expect(runs.count == 2)
        #expect(runs.map(\.status) == [.stopped, .success])
    }

    @Test
    func realRunnerPostCompletionCancelRaceDoesNotPreventNextSyncFromSucceeding() async throws {
        let fixtures = try makeRealRunnerDirectoryFixtures()
        defer { try? FileManager.default.removeItem(at: fixtures.baseURL) }

        let container = try AppDelegate.makeModelContainer(inMemory: true)
        let task = SyncTaskDataModel(
            id: UUID(),
            name: "Real Runner Post-Completion Cancel",
            sourcePath: fixtures.srcURL.path,
            sourceBookmark: nil,
            destinationPath: fixtures.dstURL.path,
            destinationBookmark: nil,
            isEnabled: true,
            triggerType: .manual,
            triggerDevicePath: nil,
            triggerInterval: nil,
            isIncremental: true
        )
        container.mainContext.insert(task)
        try container.mainContext.save()

        let runner = RecordingRsyncProcessRunner()
        let coordinator = SyncCoordinator(modelContainer: container, runner: runner)

        coordinator.startSync(taskId: task.id)
        await waitUntil { !coordinator.isSyncing(taskId: task.id) }
        #expect(task.lastRunStatus == .success)

        // Simulate a late cancel(runToken:) arriving after the run has already completed.
        let completedToken = try #require(runner.startedRequests.first?.runToken)
        runner.cancel(runToken: completedToken)

        // Subsequent run for the same taskId uses a fresh runToken and completes .success.
        coordinator.startSync(taskId: task.id)
        await waitUntil { !coordinator.isSyncing(taskId: task.id) }

        #expect(runner.startedRequests.count == 2)
        #expect(runner.startedRequests[1].runToken != completedToken)
        #expect(task.lastRunStatus == .success)
        #expect(task.lastRunMessage == L10n.syncCompleted)
        let runs = task.decodedRuns()
        #expect(runs.count == 2)
        #expect(runs.map(\.status) == [.success, .success])
    }

    @Test
    func completedWithWarningPersistsSuccessUpdatesLastSyncedTimeAndPreservesMessage() async throws {
        let container = try AppDelegate.makeModelContainer(inMemory: true)
        let task = try makeTask(in: container)
        let warning = L10n.syncCompletedVanishedFiles
        let runner = MockSyncProcessRunner(behavior: .emitAndFinish([
            .progress(0.5),
            .completedWithWarning(warning)
        ]))
        let coordinator = SyncCoordinator(modelContainer: container, runner: runner)

        coordinator.startSync(taskId: task.id)
        await waitUntil { !coordinator.isSyncing(taskId: task.id) }

        #expect(coordinator.activeStatus(for: task.id) == nil)
        #expect(task.lastRunStatus == .success)
        #expect(task.lastRunMessage == warning)
        #expect(task.lastSyncedTime != nil)
        let runs = task.decodedRuns()
        #expect(runs.count == 1)
        #expect(runs.first?.status == .success)
        #expect(runs.first?.message == warning)
        #expect(runs.first?.progress == 1.0)
    }

    @Test
    func realRunnerSameTurnCancelAndPostReturnCancelRaceClearCancelledRunTokens() async throws {
        let fixtures = try makeRealRunnerDirectoryFixtures()
        defer { try? FileManager.default.removeItem(at: fixtures.baseURL) }

        let container = try AppDelegate.makeModelContainer(inMemory: true)
        let task = SyncTaskDataModel(
            id: UUID(),
            name: "Token Cleanup Race Task",
            sourcePath: fixtures.srcURL.path,
            sourceBookmark: nil,
            destinationPath: fixtures.dstURL.path,
            destinationBookmark: nil,
            isEnabled: true,
            triggerType: .manual,
            triggerDevicePath: nil,
            triggerInterval: nil,
            isIncremental: true
        )
        container.mainContext.insert(task)
        try container.mainContext.save()

        let runner = RecordingRsyncProcessRunner()
        let coordinator = SyncCoordinator(modelContainer: container, runner: runner)

        // 1. Same-turn startSync + cancelSync never enters runner.run(), yet must leave 0 lingering tokens.
        coordinator.startSync(taskId: task.id)
        coordinator.cancelSync(taskId: task.id)
        await waitUntil { !coordinator.isSyncing(taskId: task.id) }
        #expect(runner.startedRequests.isEmpty)
        #expect(task.lastRunStatus == .stopped)
        #expect(runner.cancelledRunTokenCount == 0)

        // 2. Race cancelSync immediately after underlying.run() returns (after its defer ran).
        let taskId = task.id
        runner.setOnRunReturned {
            Task { @MainActor in
                coordinator.cancelSync(taskId: taskId)
            }
        }
        coordinator.startSync(taskId: task.id)
        await waitUntil { !coordinator.isSyncing(taskId: task.id) }
        try? await Task.sleep(for: .milliseconds(30))

        #expect(runner.startedRequests.count == 1)
        #expect(task.lastRunStatus == .success)
        #expect(runner.cancelledRunTokenCount == 0)
    }

    @Test
    func onRunFinishedDeliversWasCancellingFlagAcrossNormalAndCancelledRuns() async throws {
        let container = try AppDelegate.makeModelContainer(inMemory: true)
        let task = try makeTask(in: container)
        let runner = MockSyncProcessRunner(behavior: .waitUntilFinished)
        let coordinator = SyncCoordinator(modelContainer: container, runner: runner)

        struct FinishedEvent: Equatable {
            let taskId: UUID
            let status: SyncRunStatus
            let wasCancelling: Bool
        }

        var finishedEvents: [FinishedEvent] = []
        coordinator.onRunFinished = { taskId, status, wasCancelling in
            finishedEvents.append(FinishedEvent(taskId: taskId, status: status, wasCancelling: wasCancelling))
        }

        // 1. Normal completion delivers wasCancelling == false
        coordinator.startSync(taskId: task.id)
        await waitUntil { runner.startedRequests.count == 1 }
        runner.finishRun(taskId: task.id, with: [.completed])
        await waitUntil { !coordinator.isSyncing(taskId: task.id) }

        #expect(finishedEvents == [FinishedEvent(taskId: task.id, status: .success, wasCancelling: false)])

        // 2. Cancelled run where runner finishes with .completed delivers (.success, wasCancelling == true)
        coordinator.startSync(taskId: task.id)
        await waitUntil { runner.startedRequests.count == 2 }
        coordinator.cancelSync(taskId: task.id)
        runner.finishRun(taskId: task.id, with: [.completed])
        await waitUntil { !coordinator.isSyncing(taskId: task.id) }

        #expect(finishedEvents == [
            FinishedEvent(taskId: task.id, status: .success, wasCancelling: false),
            FinishedEvent(taskId: task.id, status: .success, wasCancelling: true)
        ])

        // 3. Cancelled run where runner finishes with .stopped delivers (.stopped, wasCancelling == true)
        coordinator.startSync(taskId: task.id)
        await waitUntil { runner.startedRequests.count == 3 }
        coordinator.cancelSync(taskId: task.id)
        runner.finishRun(taskId: task.id, with: [.stopped])
        await waitUntil { !coordinator.isSyncing(taskId: task.id) }

        #expect(finishedEvents == [
            FinishedEvent(taskId: task.id, status: .success, wasCancelling: false),
            FinishedEvent(taskId: task.id, status: .success, wasCancelling: true),
            FinishedEvent(taskId: task.id, status: .stopped, wasCancelling: true)
        ])
    }
}
