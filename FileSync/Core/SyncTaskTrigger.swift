//
//  SyncTaskTrigger.swift
//  FileSync
//
//  Created by Edward Hsu on 2026/6/18.
//

import Foundation

/// Declares the triggering mode of a synchronization task.
nonisolated enum SyncTriggerType: String, Codable, Sendable, Equatable {
    /// Manual sync triggered by user interaction.
    case manual = "manual"
    /// Triggered when a specific USB/external storage device is mounted.
    case device = "device"
    /// Triggered in real-time when file changes are detected in the source path.
    case realtime = "realtime"
    /// Triggered periodically based on a specified time interval.
    case interval = "interval"
}

/// Defines a trigger rule for executing a synchronization task.
nonisolated protocol SyncTaskTrigger: Sendable {
    /// The trigger type categorizing this rule.
    var type: SyncTriggerType { get }
}

/// A trigger that executes manually under user command.
nonisolated struct ManualTrigger: SyncTaskTrigger, Equatable {
    var type: SyncTriggerType { .manual }
}

/// A trigger that executes when a specified storage device is connected.
nonisolated struct DeviceTrigger: SyncTaskTrigger, Equatable {
    var type: SyncTriggerType { .device }
    /// The mount path or identifier of the storage device.
    var devicePath: String
}

/// A trigger that monitors the source path and executes immediately on file system modifications.
nonisolated struct RealtimeTrigger: SyncTaskTrigger, Equatable {
    var type: SyncTriggerType { .realtime }
}

/// A trigger that executes periodically at a specified interval (in minutes).
nonisolated struct IntervalTrigger: SyncTaskTrigger, Equatable {
    var type: SyncTriggerType { .interval }
    /// The interval in minutes.
    var interval: Int
}
