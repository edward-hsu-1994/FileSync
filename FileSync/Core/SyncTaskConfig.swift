//
//  SyncTaskConfig.swift
//  FileSync
//
//  Created by Edward Hsu on 2026/6/18.
//

import Foundation

/// Encapsulates detailed configuration parameters for a synchronization task.
nonisolated struct SyncTaskConfig: Codable, Sendable, Equatable {
    /// Determines whether the sync task is incremental.
    /// If `true`, only modified files are copied and extra files at the target directory are preserved.
    var isIncremental: Bool

    /// Initializes a new task configuration.
    /// - Parameter isIncremental: Whether to use incremental sync, defaults to `true`.
    init(isIncremental: Bool = true) {
        self.isIncremental = isIncremental
    }
}
