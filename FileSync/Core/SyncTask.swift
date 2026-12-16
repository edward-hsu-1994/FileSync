//
//  SyncTask.swift
//  FileSync
//
//  Created by Edward Hsu on 2026/6/18.
//

import Foundation

/// Represents a file synchronization task, encapsulating source and target paths, trigger rules, and backup settings.
nonisolated struct SyncTask: Identifiable, Sendable {
    /// The maximum number of execution runs to retain in history.
    static let runsLimit = 50

    /// Unique identifier for the synchronization task.
    var id: UUID
    /// The display name of the synchronization task.
    var name: String
    /// The source folder path and its security-scoped permission bookmark.
    var sourcePath: SyncTaskPath
    /// The destination folder path and its security-scoped permission bookmark.
    var targetPath: SyncTaskPath
    /// Indicates whether this sync task is enabled.
    var isEnabled: Bool
    /// The trigger rule that controls when this task will be executed.
    var trigger: any SyncTaskTrigger
    /// Detailed behavior configuration for the sync task execution.
    var config: SyncTaskConfig

    /// The collection of execution runs for this synchronization task.
    /// To prevent unbounded history growth, this list is capped at `runsLimit` (50) entries.
    /// When new runs are appended and this limit is exceeded, older runs are automatically discarded.
    var runs: [SyncRun] = [] {
        didSet {
            if runs.count > Self.runsLimit {
                runs.removeFirst(runs.count - Self.runsLimit)
            }
        }
    }

    /// The latest execution run for this synchronization task, or `nil` if it has not been run yet.
    var lastRun: SyncRun? {
        runs.last
    }

    /// Initializes a new file synchronization task.
    /// - Parameters:
    ///   - id: Unique identifier, defaults to a newly generated UUID.
    ///   - name: Display name of the task.
    ///   - sourcePath: Source directory path information.
    ///   - targetPath: Target directory path information.
    ///   - isEnabled: Whether the task is enabled by default, defaults to `true`.
    ///   - trigger: The trigger rule, defaults to `ManualTrigger()`.
    ///   - config: The sync options configuration, defaults to `SyncTaskConfig()`.
    ///   - runs: Initial execution history, trimmed to `runsLimit` (50) newest entries.
    init(
        id: UUID = UUID(),
        name: String,
        sourcePath: SyncTaskPath,
        targetPath: SyncTaskPath,
        isEnabled: Bool = true,
        trigger: any SyncTaskTrigger = ManualTrigger(),
        config: SyncTaskConfig = SyncTaskConfig(),
        runs: [SyncRun] = []
    ) {
        self.id = id
        self.name = name
        self.sourcePath = sourcePath
        self.targetPath = targetPath
        self.isEnabled = isEnabled
        self.trigger = trigger
        self.config = config
        if runs.count > Self.runsLimit {
            self.runs = Array(runs.suffix(Self.runsLimit))
        } else {
            self.runs = runs
        }
    }
}
