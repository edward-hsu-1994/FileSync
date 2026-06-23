//
//  SyncTaskViewModel.swift
//  FileSync
//
//  Created by Edward Hsu on 2026/6/17.
//

import Foundation

/// A non-persisted view model class used strictly for UI presentation.
/// Maps domain properties from a `SyncTask` model to UI-friendly representation.
final class SyncTaskViewModel: Identifiable {
    var id: UUID
    var name: String
    var sourcePath: String
    var destinationPath: String
    var status: SyncRunStatus
    var progress: Double // 0.0 to 1.0
    var lastSynced: Date?
    var statusMessage: String?
    var isEnabled: Bool
    var triggerType: SyncTriggerType
    var triggerDevicePath: String?
    var triggerInterval: Int? // in minutes
    var isIncremental: Bool
    var sourceBookmark: Data?
    var destinationBookmark: Data?
    
    /// Initializes the view model by mapping values from a domain `SyncTask`.
    /// - Parameter task: The source `SyncTask` domain model.
    init(from task: SyncTask) {
        self.id = task.id
        self.name = task.name
        self.sourcePath = task.sourcePath.path
        self.sourceBookmark = task.sourcePath.bookmark
        self.destinationPath = task.targetPath.path
        self.destinationBookmark = task.targetPath.bookmark
        self.isEnabled = task.isEnabled
        
        self.triggerType = task.trigger.type
        if let deviceTrigger = task.trigger as? DeviceTrigger {
            self.triggerDevicePath = deviceTrigger.devicePath
        } else {
            self.triggerDevicePath = nil
        }
        if let intervalTrigger = task.trigger as? IntervalTrigger {
            self.triggerInterval = intervalTrigger.interval
        } else {
            self.triggerInterval = nil
        }
        
        self.isIncremental = task.config.isIncremental
        
        self.status = task.lastRun?.status ?? .idle
        self.statusMessage = task.lastRun?.message
        self.lastSynced = task.runs.last(where: { $0.status == .success })?.endTime
        
        self.progress = task.lastRun?.progress ?? 0.0
        if self.status == .success {
            self.progress = 1.0
        }
    }
}
