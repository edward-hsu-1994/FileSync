//
//  SyncRunStatus.swift
//  FileSync
//
//  Created by Edward Hsu on 2026/6/18.
//

import Foundation

/// Represents the execution status of a synchronization run.
nonisolated enum SyncRunStatus: String, Codable, Sendable, Equatable {
    /// The task is idle and waiting to be run.
    case idle = "Idle"
    /// The task is currently running a sync operation.
    case syncing = "Syncing"
    /// The sync run was manually stopped by the user.
    case stopped = "Stopped"
    /// The task completed its last sync run successfully.
    case success = "Success"
    /// The task encountered an error during its last sync run.
    case error = "Error"
    /// The task is queued and waiting for resources to start execution.
    case pending = "Pending"
}
