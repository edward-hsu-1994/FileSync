//
//  SyncRun.swift
//  FileSync
//
//  Created by Edward Hsu on 2026/6/18.
//

import Foundation

/// Represents a single execution run of a synchronization task.
nonisolated struct SyncRun: Identifiable, Codable, Sendable, Equatable {
    /// Unique identifier for this run.
    var id: UUID
    /// The status of this run.
    var status: SyncRunStatus
    /// The start time of the synchronization run.
    var startTime: Date
    /// The end time of the synchronization run, nil if still running.
    var endTime: Date?
    /// Optional status or error message details.
    var message: String?
    /// The progress of the synchronization run (ranging from 0.0 to 1.0).
    var progress: Double

    /// Initializes a new synchronization run.
    /// - Parameters:
    ///   - id: Unique identifier, defaults to a newly generated UUID.
    ///   - status: The run status, defaults to `.pending`.
    ///   - startTime: The time the run started, defaults to current date.
    ///   - endTime: The time the run completed.
    ///   - message: Additional status message details.
    ///   - progress: The progress percentage, defaults to 0.0.
    init(
        id: UUID = UUID(),
        status: SyncRunStatus = .pending,
        startTime: Date = Date(),
        endTime: Date? = nil,
        message: String? = nil,
        progress: Double = 0.0
    ) {
        self.id = id
        self.status = status
        self.startTime = startTime
        self.endTime = endTime
        self.message = message
        self.progress = progress
    }
}
