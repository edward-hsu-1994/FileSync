//
//  SyncCoordinator.swift
//  FileSync
//
//  Created by Edward Hsu on 2026/6/18.
//

import Foundation
import SwiftData
import Observation

/// Coordinates sync task execution, live progress tracking, cancellation, and SwiftData persistence.
@MainActor
@Observable
final class SyncCoordinator {
    /// Transient in-memory state for an actively executing or cancelling sync task.
    struct ActiveSyncStatus: Sendable, Equatable {
        let runToken: UUID
        var status: SyncRunStatus
        var progress: Double
        var message: String
        var isCancelling: Bool = false
    }

    private let modelContainer: ModelContainer
    private let runner: any SyncProcessRunning

    private(set) var activeStatuses: [UUID: ActiveSyncStatus] = [:]
    var onRunFinished: (@MainActor (UUID, SyncRunStatus, Bool) -> Void)?

    var isAnySyncing: Bool {
        !activeStatuses.isEmpty
    }

    var syncingCount: Int {
        activeStatuses.count
    }

    init(modelContainer: ModelContainer, runner: any SyncProcessRunning = RsyncProcessRunner()) {
        self.modelContainer = modelContainer
        self.runner = runner
    }

    func activeStatus(for taskId: UUID) -> ActiveSyncStatus? {
        activeStatuses[taskId]
    }

    func isSyncing(taskId: UUID) -> Bool {
        activeStatuses[taskId] != nil
    }

    /// Recovers stale `.syncing` runs left behind by unexpected termination and backfills
    /// summary fields for legacy rows with existing `runsData`.
    func reconcileOnLaunch() {
        let context = modelContainer.mainContext
        let descriptor = FetchDescriptor<SyncTaskDataModel>()
        guard let dataModels = try? context.fetch(descriptor) else { return }

        var hasChanges = false
        let recoveryTime = Date()

        for dataModel in dataModels {
            if dataModel.runsData.isEmpty {
                if dataModel.lastRunStatus == .syncing {
                    dataModel.lastRunStatus = .stopped
                    dataModel.lastRunMessage = L10n.statusStopped
                    hasChanges = true
                }
                continue
            }

            var runs = dataModel.decodedRuns()
            var didRecoverRun = false
            for index in runs.indices where runs[index].status == .syncing {
                runs[index].status = .stopped
                runs[index].message = L10n.statusStopped
                runs[index].endTime = recoveryTime
                didRecoverRun = true
            }

            let expectedStatus = runs.last?.status ?? .idle
            let expectedMessage = runs.last?.message
            let expectedLastSynced = runs.last(where: { $0.status == .success })?.endTime

            if didRecoverRun
                || dataModel.lastRunStatus != expectedStatus
                || dataModel.lastRunMessage != expectedMessage
                || dataModel.lastSyncedTime != expectedLastSynced {
                dataModel.replaceRuns(runs)
                hasChanges = true
            }
        }

        if hasChanges {
            try? context.save()
        }
    }

    /// Starts execution for `taskId` unless it is already active/cancelling or disabled.
    func startSync(taskId: UUID) {
        guard !activeStatuses.keys.contains(taskId) else { return }

        let context = modelContainer.mainContext
        guard let dataModel = fetchTask(id: taskId, in: context), dataModel.isEnabled else {
            return
        }

        let runToken = UUID()
        let startTime = Date()
        let request = SyncExecutionRequest(
            taskId: taskId,
            runToken: runToken,
            source: SyncTaskPath(path: dataModel.sourcePath, bookmark: dataModel.sourceBookmark),
            target: SyncTaskPath(path: dataModel.destinationPath, bookmark: dataModel.destinationBookmark),
            isIncremental: dataModel.isIncremental
        )

        activeStatuses[taskId] = ActiveSyncStatus(
            runToken: runToken,
            status: .syncing,
            progress: 0.0,
            message: L10n.preparingSync,
            isCancelling: false
        )

        let runner = self.runner
        Task { @MainActor [weak self] in
            var isFinalized = false
            defer {
                if !isFinalized, let self {
                    if let currentStatus = self.activeStatuses[taskId],
                       currentStatus.runToken == runToken {
                        let wasCancelling = currentStatus.isCancelling
                        let fallbackProgress = currentStatus.progress
                        self.activeStatuses.removeValue(forKey: taskId)
                        self.persistTerminalRun(
                            taskId: taskId,
                            status: .stopped,
                            startTime: startTime,
                            message: L10n.statusStopped,
                            progress: fallbackProgress
                        )
                        self.onRunFinished?(taskId, .stopped, wasCancelling)
                    }
                }
                runner.clearCancellation(runToken: runToken)
            }

            if let currentStatus = self?.activeStatuses[taskId],
               currentStatus.runToken == runToken,
               currentStatus.isCancelling {
                return
            }

            let (stream, continuation) = AsyncStream.makeStream(of: SyncExecutionEvent.self)
            let runnerTask = Task {
                await runner.run(request: request) { event in
                    continuation.yield(event)
                }
                continuation.finish()
            }

            for await event in stream {
                guard let self else { break }
                if self.handleExecutionEvent(
                    event,
                    taskId: taskId,
                    runToken: runToken,
                    startTime: startTime
                ) {
                    isFinalized = true
                }
            }

            await runnerTask.value
            runner.clearCancellation(runToken: runToken)
        }
    }

    /// Requests cancellation for an active run while keeping `activeStatuses[taskId]` occupied
    /// until the runner emits its terminal event.
    func cancelSync(taskId: UUID) {
        guard var current = activeStatuses[taskId], !current.isCancelling else { return }
        current.isCancelling = true
        current.message = L10n.statusStopped
        activeStatuses[taskId] = current
        runner.cancel(runToken: current.runToken)
    }

    /// Starts all enabled tasks that are not currently syncing.
    func runAllSyncs() {
        let context = modelContainer.mainContext
        let descriptor = FetchDescriptor<SyncTaskDataModel>()
        guard let tasks = try? context.fetch(descriptor) else { return }

        for task in tasks where task.isEnabled && !isSyncing(taskId: task.id) {
            startSync(taskId: task.id)
        }
    }

    /// Requests cancellation for all currently active tasks.
    func pauseAllSyncs() {
        for taskId in Array(activeStatuses.keys) {
            cancelSync(taskId: taskId)
        }
    }

    /// Cancels an active sync if needed, deletes `dataModel`, and saves the context.
    func deleteTask(_ dataModel: SyncTaskDataModel) {
        let taskId = dataModel.id
        if isSyncing(taskId: taskId) {
            cancelSync(taskId: taskId)
        }
        let context = dataModel.modelContext ?? modelContainer.mainContext
        context.delete(dataModel)
        try? context.save()
    }

    /// Toggles `dataModel.isEnabled` and saves the context.
    func toggleEnabled(_ dataModel: SyncTaskDataModel) {
        dataModel.isEnabled.toggle()
        let context = dataModel.modelContext ?? modelContainer.mainContext
        try? context.save()
    }

    // MARK: - Private Helpers

    private func handleExecutionEvent(
        _ event: SyncExecutionEvent,
        taskId: UUID,
        runToken: UUID,
        startTime: Date
    ) -> Bool {
        guard let currentStatus = activeStatuses[taskId],
              currentStatus.runToken == runToken else {
            return false
        }

        switch event {
        case .progress(let progress):
            guard !currentStatus.isCancelling else { return false }
            var updated = currentStatus
            updated.progress = min(max(progress, 0.0), 1.0)
            activeStatuses[taskId] = updated
            return false

        case .syncingFile(let fileName):
            guard !currentStatus.isCancelling else { return false }
            var updated = currentStatus
            updated.message = L10n.syncingFile(fileName)
            activeStatuses[taskId] = updated
            return false

        case .sourceBookmarkRefreshed(let bookmark, let path):
            updateBookmark(taskId: taskId, isSource: true, bookmark: bookmark, path: path)
            return false

        case .targetBookmarkRefreshed(let bookmark, let path):
            updateBookmark(taskId: taskId, isSource: false, bookmark: bookmark, path: path)
            return false

        case .completed:
            activeStatuses.removeValue(forKey: taskId)
            persistTerminalRun(
                taskId: taskId,
                status: .success,
                startTime: startTime,
                message: L10n.syncCompleted,
                progress: 1.0
            )
            onRunFinished?(taskId, .success, currentStatus.isCancelling)
            return true

        case .completedWithWarning(let warningMessage):
            activeStatuses.removeValue(forKey: taskId)
            persistTerminalRun(
                taskId: taskId,
                status: .success,
                startTime: startTime,
                message: warningMessage,
                progress: 1.0
            )
            onRunFinished?(taskId, .success, currentStatus.isCancelling)
            return true

        case .stopped:
            activeStatuses.removeValue(forKey: taskId)
            persistTerminalRun(
                taskId: taskId,
                status: .stopped,
                startTime: startTime,
                message: L10n.statusStopped,
                progress: currentStatus.progress
            )
            onRunFinished?(taskId, .stopped, currentStatus.isCancelling)
            return true

        case .failed(let error):
            activeStatuses.removeValue(forKey: taskId)
            let terminalStatus: SyncRunStatus
            if currentStatus.isCancelling {
                terminalStatus = .stopped
                persistTerminalRun(
                    taskId: taskId,
                    status: .stopped,
                    startTime: startTime,
                    message: L10n.statusStopped,
                    progress: currentStatus.progress
                )
            } else {
                terminalStatus = .error
                persistTerminalRun(
                    taskId: taskId,
                    status: .error,
                    startTime: startTime,
                    message: error.localizedMessage,
                    progress: 0.0
                )
            }
            onRunFinished?(taskId, terminalStatus, currentStatus.isCancelling)
            return true
        }
    }

    private func fetchTask(id taskId: UUID, in context: ModelContext) -> SyncTaskDataModel? {
        let descriptor = FetchDescriptor<SyncTaskDataModel>(
            predicate: #Predicate<SyncTaskDataModel> { $0.id == taskId }
        )
        return try? context.fetch(descriptor).first
    }

    private func updateBookmark(taskId: UUID, isSource: Bool, bookmark: Data, path: String?) {
        let context = modelContainer.mainContext
        guard let dataModel = fetchTask(id: taskId, in: context) else { return }
        if isSource {
            dataModel.sourceBookmark = bookmark
            if let path, !path.isEmpty {
                dataModel.sourcePath = path
            }
        } else {
            dataModel.destinationBookmark = bookmark
            if let path, !path.isEmpty {
                dataModel.destinationPath = path
            }
        }
        try? context.save()
    }

    private func persistTerminalRun(
        taskId: UUID,
        status: SyncRunStatus,
        startTime: Date,
        message: String,
        progress: Double
    ) {
        let context = modelContainer.mainContext
        guard let dataModel = fetchTask(id: taskId, in: context) else { return }

        let run = SyncRun(
            status: status,
            startTime: startTime,
            endTime: Date(),
            message: message,
            progress: progress
        )
        dataModel.applyCompletedRun(run)
        try? context.save()
    }
}
