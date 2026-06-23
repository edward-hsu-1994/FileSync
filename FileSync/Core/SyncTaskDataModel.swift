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
        runsData: Data = Data()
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
    }
    
    // MARK: - Mapping Methods
    
    /// Converts a domain `SyncTask` model into a persistent `SyncTaskDataModel`.
    /// - Parameter task: The `SyncTask` domain model instance.
    /// - Returns: A newly constructed `SyncTaskDataModel` instance.
    static func fromSyncTask(_ task: SyncTask) -> SyncTaskDataModel {
        let triggerType = task.trigger.type
        let triggerDevicePath = (task.trigger as? DeviceTrigger)?.devicePath
        let triggerInterval = (task.trigger as? IntervalTrigger)?.interval
        
        // Serialize runs history to JSON data
        let codableRuns = task.runs.map { run in
            CodableSyncRun(
                id: run.id,
                status: run.status,
                startTime: run.startTime,
                endTime: run.endTime,
                message: run.message,
                progress: run.progress
            )
        }
        let runsData = (try? JSONEncoder().encode(codableRuns)) ?? Data()
        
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
            runsData: runsData
        )
    }
    
    /// Converts this persistent data model instance into a domain `SyncTask` model.
    /// - Returns: A newly constructed `SyncTask` domain model instance.
    func toSyncTask() -> SyncTask {
        let trigger: SyncTaskTrigger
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
        
        let task = SyncTask(
            id: self.id,
            name: self.name,
            sourcePath: source,
            targetPath: target,
            isEnabled: self.isEnabled,
            trigger: trigger,
            config: config
        )
        
        // Deserialize runs history from JSON data
        if let codableRuns = try? JSONDecoder().decode([CodableSyncRun].self, from: self.runsData) {
            task.runs = codableRuns.map { run in
                SyncRun(
                    id: run.id,
                    status: run.status,
                    startTime: run.startTime,
                    endTime: run.endTime,
                    message: run.message,
                    progress: run.progress
                )
            }
        }
        
        return task
    }
    
    /// Updates the properties of this persistent data model with the values from a domain `SyncTask`.
    /// - Parameter task: The source `SyncTask` domain model containing the updated values.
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
        
        // Serialize runs history
        let codableRuns = task.runs.map { run in
            CodableSyncRun(
                id: run.id,
                status: run.status,
                startTime: run.startTime,
                endTime: run.endTime,
                message: run.message,
                progress: run.progress
            )
        }
        self.runsData = (try? JSONEncoder().encode(codableRuns)) ?? Data()
    }
}

/// A private codable helper struct representing SyncRun properties for JSON serialization.
private struct CodableSyncRun: Codable {
    var id: UUID
    var status: SyncRunStatus
    var startTime: Date
    var endTime: Date?
    var message: String?
    var progress: Double
}
