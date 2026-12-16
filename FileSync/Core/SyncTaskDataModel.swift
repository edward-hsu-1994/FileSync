//
//  SyncTaskDataModel.swift
//  FileSync
//
//  Created by Edward Hsu on 2026/6/18.
//

import Foundation
import SwiftData

/// Represents the persistent storage model for a synchronization task in SwiftData.
/// Acts as a data transfer object (DTO) between the SQLite store and the `SyncTask` domain model.
@Model
final class SyncTaskDataModel {
    /// Unique identifier mapped from the domain task.
    @Attribute(.unique) var id: UUID
    /// Display name of the sync task.
    var name: String
    /// Source folder path string.
    var sourcePath: String
    /// Security-scoped bookmark data for source path.
    var sourceBookmark: Data?
    /// Destination folder path string.
    var destinationPath: String
    /// Security-scoped bookmark data for destination path.
    var destinationBookmark: Data?
    /// Indicates whether the sync task is enabled.
    var isEnabled: Bool

    // Persistent fields representing trigger properties
    var triggerType: SyncTriggerType
    var triggerDevicePath: String?
    var triggerInterval: Int?

    // Persistent fields representing configuration properties
    var isIncremental: Bool

    /// Serialized JSON data representing execution runs history.
    var runsData: Data

    /// Lightweight summary fields for UI rendering without JSON deserialization.
    var lastRunStatus: SyncRunStatus = SyncRunStatus.idle
    var lastRunMessage: String? = nil
    var lastSyncedTime: Date? = nil

    /// Initializes a new data model instance.
    init(
        id: UUID,
        name: String,
        sourcePath: String,
        sourceBookmark: Data?,
        destinationPath: String,
        destinationBookmark: Data?,
        isEnabled: Bool,
        triggerType: SyncTriggerType,
        triggerDevicePath: String?,
        triggerInterval: Int?,
        isIncremental: Bool,
        runsData: Data = Data(),
        lastRunStatus: SyncRunStatus = .idle,
        lastRunMessage: String? = nil,
        lastSyncedTime: Date? = nil
    ) {
        self.id = id
        self.name = name
        self.sourcePath = sourcePath
        self.sourceBookmark = sourceBookmark
        self.destinationPath = destinationPath
        self.destinationBookmark = destinationBookmark
        self.isEnabled = isEnabled
        self.triggerType = triggerType
        self.triggerDevicePath = triggerDevicePath
        self.triggerInterval = triggerInterval
        self.isIncremental = isIncremental
        self.runsData = runsData
        self.lastRunStatus = lastRunStatus
        self.lastRunMessage = lastRunMessage
        self.lastSyncedTime = lastSyncedTime
    }

    // MARK: - Run Serialization Helpers

    /// Encodes up to `SyncTask.runsLimit` newest runs into JSON data.
    static func encodeRuns(_ runs: [SyncRun]) -> Data {
        let cappedRuns = Self.cappedRuns(runs)
        return (try? JSONEncoder().encode(cappedRuns)) ?? Data()
    }

    /// Decodes runs from JSON data and enforces `SyncTask.runsLimit`.
    static func decodeRuns(from data: Data) -> [SyncRun] {
        guard !data.isEmpty,
              let decoded = try? JSONDecoder().decode([SyncRun].self, from: data) else {
            return []
        }
        return Self.cappedRuns(decoded)
    }

    private static func cappedRuns(_ runs: [SyncRun]) -> [SyncRun] {
        if runs.count > SyncTask.runsLimit {
            return Array(runs.suffix(SyncTask.runsLimit))
        }
        return runs
    }

    private static func summaryFields(from runs: [SyncRun]) -> (status: SyncRunStatus, message: String?, lastSyncedTime: Date?) {
        let lastRun = runs.last
        let status = lastRun?.status ?? .idle
        let message = lastRun?.message
        let lastSyncedTime = runs.last(where: { $0.status == .success })?.endTime
        return (status, message, lastSyncedTime)
    }

    // MARK: - Mapping Methods

    /// Converts a domain `SyncTask` model into a persistent `SyncTaskDataModel`.
    static func fromSyncTask(_ task: SyncTask) -> SyncTaskDataModel {
        let triggerType = task.trigger.type
        let triggerDevicePath = (task.trigger as? DeviceTrigger)?.devicePath
        let triggerInterval = (task.trigger as? IntervalTrigger)?.interval

        let cappedRuns = Self.cappedRuns(task.runs)
        let runsData = Self.encodeRuns(cappedRuns)
        let summary = Self.summaryFields(from: cappedRuns)

        return SyncTaskDataModel(
            id: task.id,
            name: task.name,
            sourcePath: task.sourcePath.path,
            sourceBookmark: task.sourcePath.bookmark,
            destinationPath: task.targetPath.path,
            destinationBookmark: task.targetPath.bookmark,
            isEnabled: task.isEnabled,
            triggerType: triggerType,
            triggerDevicePath: triggerDevicePath,
            triggerInterval: triggerInterval,
            isIncremental: task.config.isIncremental,
            runsData: runsData,
            lastRunStatus: summary.status,
            lastRunMessage: summary.message,
            lastSyncedTime: summary.lastSyncedTime
        )
    }

    /// Converts this persistent data model instance into a domain `SyncTask` model.
    func toSyncTask() -> SyncTask {
        let trigger: any SyncTaskTrigger
        switch self.triggerType {
        case .manual:
            trigger = ManualTrigger()
        case .device:
            trigger = DeviceTrigger(devicePath: self.triggerDevicePath ?? "")
        case .realtime:
            trigger = RealtimeTrigger()
        case .interval:
            trigger = IntervalTrigger(interval: self.triggerInterval ?? 5)
        }

        let source = SyncTaskPath(path: self.sourcePath, bookmark: self.sourceBookmark)
        let target = SyncTaskPath(path: self.destinationPath, bookmark: self.destinationBookmark)
        let config = SyncTaskConfig(isIncremental: self.isIncremental)
        let runs = Self.decodeRuns(from: self.runsData)

        return SyncTask(
            id: self.id,
            name: self.name,
            sourcePath: source,
            targetPath: target,
            isEnabled: self.isEnabled,
            trigger: trigger,
            config: config,
            runs: runs
        )
    }

    /// Updates the properties of this persistent data model with the values from a domain `SyncTask`.
    func update(with task: SyncTask) {
        self.name = task.name
        self.sourcePath = task.sourcePath.path
        self.sourceBookmark = task.sourcePath.bookmark
        self.destinationPath = task.targetPath.path
        self.destinationBookmark = task.targetPath.bookmark
        self.isEnabled = task.isEnabled

        self.triggerType = task.trigger.type
        self.triggerDevicePath = (task.trigger as? DeviceTrigger)?.devicePath
        if let intervalTrigger = task.trigger as? IntervalTrigger {
            self.triggerInterval = intervalTrigger.interval
        } else {
            self.triggerInterval = nil
        }

        self.isIncremental = task.config.isIncremental

        let cappedRuns = Self.cappedRuns(task.runs)
        self.runsData = Self.encodeRuns(cappedRuns)
        let summary = Self.summaryFields(from: cappedRuns)
        self.lastRunStatus = summary.status
        self.lastRunMessage = summary.message
        self.lastSyncedTime = summary.lastSyncedTime
    }

    /// Decodes the stored execution history runs without constructing a full `SyncTask`.
    func decodedRuns() -> [SyncRun] {
        Self.decodeRuns(from: self.runsData)
    }

    /// Appends a completed run, enforces the 50-run history cap, and updates summary fields.
    func applyCompletedRun(_ run: SyncRun) {
        var runs = decodedRuns()
        runs.append(run)
        replaceRuns(runs)
    }

    /// Replaces the stored execution history runs, enforces the 50-run history cap, and updates summary fields.
    func replaceRuns(_ runs: [SyncRun]) {
        let cappedRuns = Self.cappedRuns(runs)
        self.runsData = Self.encodeRuns(cappedRuns)
        let summary = Self.summaryFields(from: cappedRuns)
        self.lastRunStatus = summary.status
        self.lastRunMessage = summary.message
        self.lastSyncedTime = summary.lastSyncedTime
    }
}
